import 'dart:async';
import 'dart:collection';

import 'package:ble_meshkit/src/beacon/iv_update_manager.dart';
import 'package:ble_meshkit/src/beacon/iv_update_tx_context.dart';
import 'package:ble_meshkit/src/beacon/secure_network_beacon.dart';
import 'package:ble_meshkit/src/control/heartbeat_message.dart';
import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/messages/access_message_handler.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/messages/proxy_configuration_message_handler.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/opcodes/transport_layer_opcodes.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/transport/data_transport_delegator.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer_callback.dart';
import 'package:ble_meshkit/src/transport/network_layer.dart';
import 'package:ble_meshkit/src/transport/upper_transport_layer.dart';
import 'package:ble_meshkit/src/transport/upper_transport_layer_callback.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit/src/utils/mesh_utils.dart';
import 'package:chirp/chirp.dart';
import 'package:clock/clock.dart';

/// Sends and receives mesh messages through one proxy in an explicitly owned network.
class MeshTransport {
  /// Shares IV coordination and accepted ACK routing through [networkContext].
  MeshTransport({
    required MeshNetworkContext networkContext,
    required DataTransportDelegator dataTransportDelegator,
    Duration? ackTimeout,
    Duration? minPduSendInterval,
  }) : _networkContext = networkContext,
       _storage = networkContext.storage,
       _ivUpdateManager = networkContext.ivUpdateManager,
       _dataTransportDelegator = dataTransportDelegator,
       _ackTimeout = ackTimeout ?? const Duration(milliseconds: _waitForAckTimeoutMs),
       _minPduSendInterval = minPduSendInterval ?? _defaultMinPduSendInterval {
    _unregisterFromNetwork = _networkContext.registerTransport(
      onAcknowledgement: (message) {
        if (!_closed) {
          _handleReceivedControlMessages(message);
        }
      },
      onClose: cancelAllTransactions,
    );
    _ivStateSubscription = _ivUpdateManager.stateChanges.listen((_) {
      unawaited(
        sendMeshBeacon().catchError((Object error, StackTrace stackTrace) {
          _logger.error('Failed to announce IV state: $error');
          _logger.error('Stack trace: $stackTrace');
        }),
      );
    });
  }
  final MeshNetworkContext _networkContext;
  final MeshStorage _storage;
  final DataTransportDelegator _dataTransportDelegator;
  final IvUpdateManager _ivUpdateManager;
  late final void Function() _unregisterFromNetwork;

  StreamSubscription? _ivStateSubscription;
  bool _closed = false;

  final _logger = meshLogger.child(name: 'MeshTransport');

  // TX retransmission constants
  // The acknowledged message timeout should be set to a minimum of 30 seconds. See Mesh Profile Specification v1.1, Section 3.7.4.2.
  // In reality 30 sec is way too long so we will use about 1 or 2 sec + TTL-based multiplier
  static const int _waitForAckTimeoutMs = 30 * 1000;
  final Duration _ackTimeout;

  static const int _ttlMultiplierMs = 50;
  static const int _maxRetransmitAttempts = 3;

  // Minimum interval between any two outgoing proxy PDUs, enforced globally by
  // [sendPdu]. It spaces the segments of a single message (preventing BLE packet
  // concatenation) and, with per-destination transactions running in parallel,
  // caps the total PDU rate at the level of a single serialised segment stream
  // so the proxy's relay/advertising buffers are never filled faster than that.
  // The default is the segment transmission interval of the SAR Transmitter
  // state (MshPRT v1.1 §4.2.48.1: SAR Segment Interval Step default 0b0101 →
  // 60ms); override it via the constructor to match the relay capacity of the
  // target network.
  static const _defaultMinPduSendInterval = Duration(milliseconds: 60);
  final Duration _minPduSendInterval;

  /// Pending tail of the global PDU send chain; all [sendPdu] calls execute
  /// strictly in call order through this chain.
  Future<void> _pduSendChain = Future.value();

  /// Completion time of the most recent PDU send, used to enforce [_minPduSendInterval].
  DateTime? _lastPduSentAt;

  /// FIFO queue for messages waiting to be sent
  final Queue<_QueuedMessage> _messageQueue = Queue();

  /// Whether queue processing is currently active
  bool _isProcessingQueue = false;

  /// Active TX states indexed by ACK key (src-dst-seqZero)
  final Map<String, _TxState> _activeTx = {};

  /// Source-destination pairs currently building PDUs before TX registration.
  final Set<(int, int)> _pendingTx = {};

  final _sourceSendQueue = _SourceSendQueue();

  /// Gives the upper transport layer access to the storage and to the sequence numbers of the network layer.
  late final UpperTransportLayerDelegator upperTransportLayerDelegator = UpperTransportLayerDelegator(
    getStorage: () => _storage,
    getSequenceNumber: (int unicastAddress) async => await networkLayer.getNextSequenceNumber(unicastAddress),
  );

  /// The upper transport layer of this transport, which encrypts and decrypts access payloads.
  late final upperTransportLayer = UpperTransportLayer(callback: upperTransportLayerDelegator);

  /// Lets the lower transport layer send Segment Acknowledgment messages through [sendMessage].
  ///
  /// A reassembly timeout is logged and passed on to the [DataTransportDelegator].
  late final lowerTransportLayerDelegator = LowerTransportLayerDelegator(
    sendSegmentAcknowledgementMessage: (message) async {
      _logger.tx('Sending segment acknowledgement message');
      await sendMessage(message);
    },
    onIncompleteTimerExpired: (List<int> src, int segO) {
      _logger.rx(
        'Message reassembly timed out: src=${src.toByteString()} nextExpectedSegO=$segO',
        level: ChirpLogLevel.warning,
      );
      _dataTransportDelegator.onIncompleteTimerExpired(src, segO);
    },
  );

  /// The lower transport layer of this transport, which segments and reassembles messages.
  late final lowerTransportLayer = LowerTransportLayer(callback: lowerTransportLayerDelegator, storage: _storage);

  /// The network layer of this transport, which assigns sequence numbers and encrypts and obfuscates network PDUs.
  late final networkLayer = NetworkLayer(storage: _storage, ivUpdateManager: _ivUpdateManager);

  /// Returns true if a segmented unicast TX from [src] to [dst] is in flight
  /// or being prepared.
  bool _hasActiveSegmentedTransaction(int src, int dst) {
    return _activeTx.values.any((tx) => tx.src == src && tx.dst == dst) || _pendingTx.contains((src, dst));
  }

  bool _reserveTransaction(int src, int dst) {
    // Spec §3.5.3.3.1 prohibits concurrent segmented TX to the same (src, dst) pair, so
    // transactions to different destinations may run in parallel. A transaction to an
    // unreachable node then only stalls its own destination instead of holding up every
    // other queued message for the full retransmit budget.
    //
    // Parallel transactions must not raise the segment rate on air: when the proxy relays
    // segments for a non-adjacent node, interleaved segment streams can overflow the relay's
    // advertising buffer pool so the remote node never assembles the full PDU.
    // That is prevented by the global PDU pacing in [sendPdu], which caps the total outgoing rate
    // at the level of a single serialised segment stream regardless of how many transactions are in flight.
    if (_hasActiveSegmentedTransaction(src, dst)) {
      return false;
    }
    _pendingTx.add((src, dst));
    return true;
  }

  /// [supersedeKey] opts the message into queue superseding: if a message with
  /// an equal key is still waiting in the queue (not yet transmitted), it is
  /// replaced in place by this one instead of appending. In-flight transactions
  /// are never affected. Callers decide what may supersede what; keys should
  /// have value equality (e.g. String). Without a key the queue is strict FIFO.
  Future<void> sendMessage(Message message, {Object? supersedeKey}) async {
    _ensureOpen();
    assert(message.pduType != null, 'PDU type is required');
    assert(message.src != null, 'Source address is required');
    assert(message.dst != null, 'Destination address is required');

    final int srcInt = HexUtils.int16fromBytes(message.src!);
    final int dstInt = HexUtils.int16fromBytes(message.dst!);
    final bool isUnicast = MeshUtils.isUnicastAddress(dstInt);

    // Segmentation must be predicted before any PDU building so that queued messages
    // are stored without pre-allocated SEQs — SEQs are assigned at actual send time.
    final bool likelySegmented = _isLikelySegmented(message);
    final bool needsTracking = likelySegmented && isUnicast;

    if (needsTracking && !_reserveTransaction(srcInt, dstInt)) {
      if (supersedeKey != null) {
        for (final queued in _messageQueue) {
          if (queued.supersedeKey == supersedeKey) {
            _logger.tx(
              'Superseding queued message for dst 0x${dstInt.toByteString(4)} '
              '(supersedeKey: $supersedeKey)',
            );
            queued.message = message;
            queued.needsTracking = needsTracking;
            _processQueue();
            return;
          }
        }
      }
      _logger.tx(
        'Queueing message for dst 0x${dstInt.toByteString(4)}: '
        'active transaction in progress',
      );
      _messageQueue.add(_QueuedMessage(message: message, needsTracking: needsTracking, supersedeKey: supersedeKey));
      _processQueue();
      return;
    }

    final burst = _buildAndSendImmediate(message, needsTracking: needsTracking);
    unawaited(burst.submitted.catchError((_) {}));
    await burst.sent;
  }

  /// Builds all PDU layers and immediately hands the message to [_sendMessageImmediate].
  /// Called both for direct sends and when a queued message is dequeued, ensuring SEQs
  /// are always allocated at the moment of transmission.
  _SourceSendBurst _buildAndSendImmediate(Message message, {required bool needsTracking}) {
    final srcInt = HexUtils.int16fromBytes(message.src!);
    return _sourceSendQueue.enqueue(
      src: srcInt,
      submit: () => _submitInitialBurst(message, needsTracking: needsTracking),
    );
  }

  Future<List<Future<void>>> _submitInitialBurst(Message message, {required bool needsTracking}) async {
    final srcInt = HexUtils.int16fromBytes(message.src!);
    final dstInt = HexUtils.int16fromBytes(message.dst!);
    String? ackKey;
    IvUpdateTxContext? context;
    final sendFutures = <Future<void>>[];

    try {
      _ensureOpen();
      context = await _ivUpdateManager.retainTransmission();
      _ensureOpen();
      await upperTransportLayer.createUpperTransportPdu(message: message, transmitIvIndex: context.ivIndex);
      lowerTransportLayer.createMeshMessage(message: message);
      await networkLayer.createNetworkPdu(message: message);

      // Actual segment count may differ from the pre-send prediction for edge-case payloads.
      final bool actualNeedsTracking = needsTracking && message.networkLayerPdu.length > 1;

      // Info is visible in release logs: skip the clear-text parameters, they can
      // carry secrets such as keys or PINs. The full payload is logged at
      // verbose level by the upper transport layer.
      _logger.tx(
        'Sending message: ${message.runtimeType}(opcode: ${message.opcode?.toByteString()}, '
        'src: ${message.src?.toByteString()}, dst: ${message.dst?.toByteString()}, '
        'sequenceNumber: ${message.sequenceNumber?.toByteString()}, parameterBytes: ${message.parameters?.length})',
        level: ChirpLogLevel.info,
      );

      if (actualNeedsTracking) {
        final sequenceNumber = HexUtils.int24fromBytes(message.sequenceNumber!);
        final seqZero = MeshUtils.calculateSeqZero(sequenceNumber);

        ackKey = _makeAckKey(srcInt, dstInt, seqZero);
        final segmentCount = message.networkLayerPdu.length;

        final txState = _TxState(
          message: message,
          src: srcInt,
          dst: dstInt,
          seqZero: seqZero,
          ttl: message.ttl,
          segmentCount: segmentCount,
          missingSegments: List<int>.generate(segmentCount, (i) => i),
          context: context.retain(),
        );

        _activeTx[ackKey] = txState;

        _logger.tx('Registered TX: $ackKey ($segmentCount segments)');
      }

      for (int i = 0; i < message.networkLayerPdu.length; i++) {
        final networkLayerPdu = message.networkLayerPdu[i];
        _logger.tx(
          'Processing network layer PDU ${i + 1}/${message.networkLayerPdu.length}: ${networkLayerPdu.toByteString()}',
        );

        sendFutures.add(
          sendPdu(pduType: message.pduType!, pdu: networkLayerPdu).catchError((Object e, StackTrace stackTrace) {
            _logger.tx('Failed to send network PDU: $e', level: ChirpLogLevel.error);
            _logger.error('Stack trace: $stackTrace');

            if (actualNeedsTracking && ackKey != null) {
              final txState = _activeTx.remove(ackKey);
              txState?.timer?.cancel();
              _releaseContext(txState?.context);
              _logger.tx('Cleaned up failed TX: $ackKey');
            }

            throw e;
          }),
        );
      }

      if (actualNeedsTracking && ackKey != null) {
        final registeredAckKey = ackKey;
        unawaited(
          Future.wait<void>(sendFutures).then((_) {
            final txState = _activeTx[registeredAckKey];
            if (txState != null) {
              _startRetransmitTimer(registeredAckKey, txState);
            }
          }, onError: (_, _) {}),
        );
      }

      return sendFutures;
    } catch (e, stackTrace) {
      _logger.tx('Error preparing message: $e', level: ChirpLogLevel.error);
      _logger.error('Stack trace: $stackTrace');

      if (needsTracking && ackKey != null) {
        final txState = _activeTx.remove(ackKey);
        txState?.timer?.cancel();
        _releaseContext(txState?.context);
        _logger.tx('Cleaned up failed TX: $ackKey');
      }

      rethrow;
    } finally {
      final retainedContext = context;
      if (retainedContext != null) {
        // ACKs and cancellation may release the transaction before its writes settle.
        unawaited(
          Future.wait<void>(sendFutures).then(
            (_) {
              _releaseContext(retainedContext);
            },
            onError: (Object _, StackTrace _) {
              _releaseContext(retainedContext);
            },
          ),
        );
      }
      if (needsTracking) {
        _pendingTx.remove((srcInt, dstInt));
        unawaited(_processQueue());
      }
    }
  }

  /// Returns true if [message] will produce more than one lower transport segment,
  /// using the same thresholds as [LowerTransportLayer.wrapAccessMessage].
  bool _isLikelySegmented(Message message) {
    if (message is AccessMessage) {
      final accessPdu = message.accessPdu;
      if (accessPdu == null) {
        return false;
      }
      return (accessPdu.length + UpperTransportLayer.minimumTransmicLength) >
          LowerTransportLayer.maxUnsegmentedAccessSize;
    } else if (message is ControlMessage) {
      final params = message.parameters;
      if (params == null) {
        return false;
      }
      return params.length > LowerTransportLayer.maxUnsegmentedControlSize;
    }
    return false;
  }

  void _startRetransmitTimer(String ackKey, _TxState txState) {
    txState.timer?.cancel();
    final timeout = _ackTimeout + Duration(milliseconds: _ttlMultiplierMs * txState.ttl);

    // Apply exponential backoff
    final backoffFactor = 1 << txState.attempts.clamp(0, 3);
    final backoffTimeout = Duration(milliseconds: timeout.inMilliseconds * backoffFactor);

    txState.timer = Timer(backoffTimeout, () => _onRetransmitTimeout(ackKey));
  }

  void _onRetransmitTimeout(String ackKey) {
    final txState = _activeTx[ackKey];
    if (txState == null) return;

    txState.attempts++;

    _logger.tx('Retransmit timeout for $ackKey (attempt ${txState.attempts}/$_maxRetransmitAttempts)');

    if (txState.attempts >= _maxRetransmitAttempts) {
      _failTransaction(ackKey, 'Max retransmit attempts exceeded');
      return;
    }

    _queueRetransmit(ackKey, txState);
  }

  void _queueRetransmit(String ackKey, _TxState txState) {
    if (txState.retransmitPending) {
      _logger.tx('Retransmit already queued for $ackKey');
      return;
    }

    txState.retransmitPending = true;
    final burst = _sourceSendQueue.enqueue(src: txState.src, submit: () => _submitRetransmitBurst(ackKey));
    unawaited(burst.submitted.catchError((_) {}));
    unawaited(
      burst.sent.catchError((Object e, StackTrace stackTrace) {
        _logger.error('Retransmit failed for $ackKey: $e');
        _logger.error('Stack trace: $stackTrace');
        _failTransaction(ackKey, 'Retransmit error: $e');
      }),
    );
  }

  Future<List<Future<void>>> _submitRetransmitBurst(String ackKey) async {
    final txState = _activeTx[ackKey];
    if (txState == null || _closed) return const [];

    final segments = txState.missingSegments;
    if (segments.isEmpty) {
      txState.retransmitPending = false;
      return const [];
    }

    _logger.tx(
      'Retransmitting segments $segments for dst 0x${txState.dst.toRadixString(16).padLeft(4, '0')} '
      '(attempt ${txState.attempts + 1}/$_maxRetransmitAttempts)',
    );

    final context = txState.context.retain();
    final sendFutures = <Future<void>>[];
    try {
      for (final segIndex in List<int>.of(segments)) {
        final currentTxState = _activeTx[ackKey];
        if (currentTxState == null) {
          return sendFutures;
        }
        if (!currentTxState.missingSegments.contains(segIndex)) {
          continue;
        }
        if (segIndex < currentTxState.message.lowerTransportLayerPdu!.length) {
          final newNetworkPdu = await networkLayer.createRetransmitNetworkLayerPdu(
            message: currentTxState.message,
            segmentIndex: segIndex,
          );

          if (_closed || !identical(_activeTx[ackKey], currentTxState)) {
            return sendFutures;
          }

          if (newNetworkPdu != null) {
            _logger.tx('Resending segment $segIndex with new SEQ');
            sendFutures.add(sendPdu(pduType: ProxyPduType.networkPdu, pdu: newNetworkPdu));
          } else {
            _logger.tx('Failed to create retransmit Network PDU for segment $segIndex', level: ChirpLogLevel.error);
          }
        }
      }

      unawaited(
        Future.wait<void>(sendFutures).then((_) {
          final currentTxState = _activeTx[ackKey];
          if (currentTxState != null) {
            _startRetransmitTimer(ackKey, currentTxState);
          }
        }, onError: (_, _) {}),
      );
      return sendFutures;
    } catch (e, stackTrace) {
      _logger.error('Retransmit failed for $ackKey: $e');
      _logger.error('Stack trace: $stackTrace');
      _failTransaction(ackKey, 'Retransmit error: $e');
      rethrow;
    } finally {
      unawaited(
        Future.wait<void>(sendFutures).then(
          (_) {
            _releaseContext(context);
          },
          onError: (Object _, StackTrace _) {
            _releaseContext(context);
          },
        ),
      );
      final currentTxState = _activeTx[ackKey];
      if (currentTxState != null) {
        currentTxState.retransmitPending = false;
      }
    }
  }

  void _completeTransaction(String ackKey) {
    final txState = _activeTx.remove(ackKey);
    txState?.timer?.cancel();
    _releaseContext(txState?.context);

    _logger.tx('Transaction complete: $ackKey');
    _processQueue();
  }

  void _failTransaction(String ackKey, String reason) {
    final txState = _activeTx.remove(ackKey);
    txState?.timer?.cancel();
    _releaseContext(txState?.context);

    _logger.tx('Transaction failed: $ackKey - $reason', level: ChirpLogLevel.warning);
    _logger.tx('Active sending list: ${_activeTx.length}');
    _processQueue();
  }

  String _makeAckKey(int src, int dst, int seqZero) {
    return '${src.toRadixString(16)}-${dst.toRadixString(16)}-$seqZero';
  }

  /// Sends a single proxy PDU, paced through the global send chain: sends are
  /// executed strictly in call order with at least [_minPduSendInterval] between
  /// them, so interleaved segments of parallel transactions (including
  /// retransmits) never burst faster than a single serialised segment stream.
  Future<void> sendPdu({required int pduType, required List<int> pdu}) {
    final send = _pduSendChain.then((_) async {
      _ensureOpen();
      final lastSentAt = _lastPduSentAt;
      if (lastSentAt != null) {
        final elapsed = clock.now().difference(lastSentAt);
        final wait = _minPduSendInterval - (elapsed.isNegative ? Duration.zero : elapsed);
        if (wait > Duration.zero) {
          await Future<void>.delayed(wait);
        }
      }
      try {
        await _ivUpdateManager.waitForSendSlot(_minPduSendInterval);
        _ensureOpen();
        await _sendPduNow(pduType: pduType, pdu: pdu);
      } finally {
        _lastPduSentAt = clock.now();
      }
    });
    // Keep the chain alive after a failed send; the error still reaches the caller.
    _pduSendChain = send.then((_) {}, onError: (_) {});
    return send;
  }

  Future<void> _sendPduNow({required int pduType, required List<int> pdu}) async {
    final segments = await _dataTransportDelegator.processDataToSend(pduType: pduType, data: pdu);
    _ensureOpen();
    if (segments.length == 1) {
      _logger.tx('  Sending PDU ${segments[0].toByteString()}');
      await _dataTransportDelegator.sendData(segments[0]);
    } else {
      for (int j = 0; j < segments.length; j++) {
        final segment = segments[j];
        _logger.tx('  Sending SAR segment ${j + 1}/${segments.length}: ${segment.toByteString()}');

        _ensureOpen();
        await _dataTransportDelegator.sendData(segment);

        if (j < segments.length - 1) {
          await Future.delayed(const Duration(milliseconds: 20));
        }
      }
    }
  }

  /// Processes [data] received from the bearer and returns the resulting message.
  ///
  /// Returns `null` after the transport was closed, while a segmented bearer PDU is incomplete, for a Mesh Beacon and
  /// for a network PDU that is dropped. Otherwise `rawMessage` is the received message and `parsedMessage` its
  /// decoded status message, which stays `null` when the message has none, for example a segment that does not
  /// complete its message.
  Future<({ReceivedMessage rawMessage, StatusMessage? parsedMessage})?> receiveData(List<int> data) async {
    if (_closed) {
      return null;
    }
    final receivedReassembledPdu = await _dataTransportDelegator.processReceivedData(data);

    try {
      if (receivedReassembledPdu == null || receivedReassembledPdu.isEmpty) {
        _logger.rx('PDU reassembly in progress, waiting for more segments');
        return null;
      }

      _logger.rx('Received mesh data: ${receivedReassembledPdu.toByteString()}');

      final pduType = receivedReassembledPdu[0];
      final pduData = receivedReassembledPdu.length > 1 ? receivedReassembledPdu.sublist(1) : <int>[];

      _logger.rx('PDU Type: 0x${pduType.toByteString()}', level: ChirpLogLevel.trace);

      final message = ReceivedMessage();
      message.pduType = pduType;

      if (pduType == ProxyPduType.meshBeacon) {
        await _handleMeshBeacon(pduData);
        return null;
      }

      if (pduType == ProxyPduType.networkPdu || pduType == ProxyPduType.proxyConfiguration) {
        message.networkLayerPdu = [pduData];
        return await _handleNetworkPdu(message);
      }

      _logger.rx('Unknown PDU: ${receivedReassembledPdu.toByteString()}', level: ChirpLogLevel.error);
    } catch (e) {
      _logger.rx('Error handling proxy notification: $e', level: ChirpLogLevel.error);
    }
    return null;
  }

  Future<({ReceivedMessage rawMessage, StatusMessage? parsedMessage})?> _handleNetworkPdu(
    ReceivedMessage message,
  ) async {
    if (!await networkLayer.processNetworkPdu(message: message)) {
      return null;
    }
    final transportPdu = message.lowerTransportLayerPdu!.first;
    if (message.pduType == ProxyPduType.networkPdu && (transportPdu.first & 0x80) == 0) {
      final ivSeq =
          (HexUtils.int32fromBytes(message.ivIndex!) << 24) | HexUtils.int24fromBytes(message.sequenceNumber!);
      if (!await _storage.claimReceivedNetworkSequence(HexUtils.int16fromBytes(message.src!), ivSeq)) {
        return null;
      }
    }
    await lowerTransportLayer.processLowerTransportPdu(message: message);

    if (message.upperTransportLayerPdu == null) {
      return (rawMessage: message, parsedMessage: null);
    }
    await upperTransportLayer.processUpperTransportPdu(message: message);

    if (message.ctl == 0x00) {
      _logger.rx('Access PDU: ${message.accessPdu?.toByteString()}');
      final parsedMessage = AccessMessageHandler().handle(message);
      if (parsedMessage != null) {
        _logger.rx(
          'Received access message from 0x${message.src!.toByteString('')}: $parsedMessage',
          level: ChirpLogLevel.info,
        );
        return (rawMessage: message, parsedMessage: parsedMessage);
      } else {
        return (rawMessage: message, parsedMessage: null);
      }
    } else if (message.ctl == 0x01) {
      _logger.rx(
        'Transport Control PDU: ${message.opcode?.toByteString()} ${message.transportControlPdu?.toByteString()}',
      );
      if (message.pduType == ProxyPduType.networkPdu && message.opcode == TransportLayerOpcodes.sarAckOpcode) {
        // Only one proxy can claim this ACK; its transaction can belong to another.
        _networkContext.dispatchAcknowledgement(message);
        return (rawMessage: message, parsedMessage: null);
      }
      final parsedMessage = _handleReceivedControlMessages(message);
      return (rawMessage: message, parsedMessage: parsedMessage);
    } else {
      _logger.rx('Unknown control message type: ${message.ctl}', level: ChirpLogLevel.error);
    }
    return (rawMessage: message, parsedMessage: null);
  }

  StatusMessage? _handleReceivedControlMessages(ReceivedMessage message) {
    if (message.ctl != 0x01) return null;

    if (message.opcode == TransportLayerOpcodes.sarAckOpcode) {
      final payload = message.transportControlPdu;
      _logger.rx('Received SAR ACK message: ${payload?.toByteString()}');

      if (payload == null || payload.length < 6) {
        _logger.warning('ACK payload too short: expected >=6 bytes, got ${payload?.length ?? 0}');
        return null;
      }

      final originalSrc = HexUtils.int16fromBytes(message.dst!);
      final originalDst = HexUtils.int16fromBytes(message.src!);
      final seqZero = _extractSeqZeroFromAck(payload);

      final blockAckBytes = payload.sublist(2, 6);
      final blockAck = (blockAckBytes[0] << 24) | (blockAckBytes[1] << 16) | (blockAckBytes[2] << 8) | blockAckBytes[3];

      final ackKey = _makeAckKey(originalSrc, originalDst, seqZero);
      final txState = _activeTx[ackKey];

      if (txState == null) {
        _logger.rx('ACK did not match any inflight message: $ackKey', level: ChirpLogLevel.trace);
        return null;
      }

      _logger.rx('Processing ACK for $ackKey: blockAck=0x${blockAck.toRadixString(16)}', level: ChirpLogLevel.trace);

      // Update missing segments based on block ACK
      final newMissing = <int>[];
      for (int i = 0; i < txState.segmentCount; i++) {
        if ((blockAck & (1 << i)) == 0) {
          newMissing.add(i);
        }
      }
      txState.missingSegments = newMissing;

      if (newMissing.isEmpty) {
        _logger.rx('All segments ACKed for $ackKey');
        _completeTransaction(ackKey);
      } else {
        _logger.rx('Partial ACK received for $ackKey: missing $newMissing');
        txState.timer?.cancel();
        _queueRetransmit(ackKey, txState);
      }

      return null;
    } else if (message.opcode == TransportLayerOpcodes.heartbeatOpcode) {
      try {
        final hb = HeartbeatMessage.parseFromReceived(message);
        _logger.rx('Received heartbeat message: $hb');
        return null;
      } catch (e) {
        _logger.rx('Error parsing heartbeat message: $e', level: ChirpLogLevel.error);
      }
    } else {
      final parsedMessage = ProxyConfigurationMessageHandler().handle(message);
      if (parsedMessage != null) {
        _logger.rx('Parsed proxy configuration message: $parsedMessage');
        return parsedMessage;
      }
    }
    return null;
  }

  int _extractSeqZeroFromAck(List<int> ackParameters) {
    final b0 = ackParameters[0] & 0x7F;
    final b1 = (ackParameters[1] >> 2) & 0x3F;
    return (b0 << 6) | b1;
  }

  Future<void> _processQueue() async {
    if (_isProcessingQueue || _messageQueue.isEmpty) {
      return;
    }

    _isProcessingQueue = true;

    try {
      // Collect sendable and blocked messages
      final toSend = <_QueuedMessage>[];
      final blocked = <_QueuedMessage>[];

      for (final queued in _messageQueue) {
        final srcInt = HexUtils.int16fromBytes(queued.message.src!);
        final dstInt = HexUtils.int16fromBytes(queued.message.dst!);
        if (queued.needsTracking && _hasActiveSegmentedTransaction(srcInt, dstInt)) {
          blocked.add(queued);
        } else {
          toSend.add(queued);
        }
      }
      _logger.tx('Blocked list: ${blocked.length}');
      _logger.tx('To send list: ${toSend.length}');

      // Rebuild queue: blocked messages stay, sendable ones are removed
      _messageQueue.clear();
      _messageQueue.addAll(blocked);

      if (toSend.isEmpty) {
        _logger.debug('All queued messages are for busy destinations, pausing queue processing');
        return;
      }

      // Send all sendable messages in FIFO order
      for (final queued in toSend) {
        final srcInt = HexUtils.int16fromBytes(queued.message.src!);
        final dstInt = HexUtils.int16fromBytes(queued.message.dst!);

        if (queued.needsTracking && !_reserveTransaction(srcInt, dstInt)) {
          _messageQueue.add(queued);
          continue;
        }

        _logger.tx(
          'Processing queued message for dst 0x${dstInt.toByteString(4)} '
          '(${_messageQueue.length} messages remaining in queue)',
        );

        try {
          // Build PDUs with fresh SEQs at dequeue time (not before queuing).
          final burst = _buildAndSendImmediate(queued.message, needsTracking: queued.needsTracking);
          unawaited(
            burst.sent.catchError((Object e, StackTrace stackTrace) {
              _logger.tx('Queued message send failed: $e', level: ChirpLogLevel.error);
              _logger.error('Stack trace: $stackTrace');
            }),
          );
          await burst.submitted;
        } catch (e) {
          _logger.tx('Failed to send queued message: $e', level: ChirpLogLevel.error);
        }
      }
    } finally {
      _isProcessingQueue = false;
    }
  }

  Future<void> _handleMeshBeacon(List<int> pduData) async {
    try {
      _logger.rx('Received Mesh Beacon PDU: ${pduData.toByteString()}');

      final beacon = SecureNetworkBeacon.fromPdu(pduData);
      _logger.rx('Parsed beacon: $beacon');

      final networkKey = await _storage.getNetworkKey();
      if (networkKey == null) {
        _logger.rx('Cannot authenticate beacon: Network key not found', level: ChirpLogLevel.warning);
        return;
      }

      final isValid = beacon.authenticate(networkKey);
      if (!isValid) {
        _logger.rx('Beacon authentication failed', level: ChirpLogLevel.warning);
        return;
      }

      _logger.rx('Beacon authenticated successfully');

      final wasUpdated = await _ivUpdateManager.processBeacon(
        beaconIvIndex: beacon.ivIndex,
        beaconIvUpdateFlag: beacon.ivUpdateFlag,
      );

      if (wasUpdated) {
        _logger.rx(
          'IV Index updated from beacon: ${HexUtils.int32fromBytes(beacon.ivIndex)}, '
          'IV Update flag: ${beacon.ivUpdateFlag}',
          level: ChirpLogLevel.info,
        );
      }
    } catch (e, stackTrace) {
      _logger.rx('Error handling Mesh Beacon: $e', level: ChirpLogLevel.error);
      _logger.rx('Stack trace: $stackTrace', level: ChirpLogLevel.error);
    }
  }

  /// Sends a Secure Network Beacon with the current IV Index and IV Update flag over the bearer.
  ///
  /// The Key Refresh flag is always cleared. Rethrows when the network key or the IV Index is missing or the
  /// send fails.
  Future<void> sendMeshBeacon() async {
    try {
      final networkKey = await _storage.getNetworkKey();
      if (networkKey == null) {
        throw Exception('Cannot send beacon: Network key not found');
      }

      final state = await _ivUpdateManager.getState();
      final ivIndex = state.ivIndex;
      if (ivIndex == null || ivIndex.isEmpty) {
        throw Exception('Cannot send beacon: IV Index not found');
      }

      final ivUpdateInProgress = state.isInProgress;

      final beacon = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: false,
        ivUpdateFlag: ivUpdateInProgress,
      );

      _logger.tx('Sending Mesh Beacon: $beacon');

      final beaconPdu = beacon.toPdu();
      await sendPdu(pduType: ProxyPduType.meshBeacon, pdu: beaconPdu);

      _logger.tx(
        'Mesh Beacon sent: IV Index=${HexUtils.int32fromBytes(ivIndex)}, '
        'IV Update=$ivUpdateInProgress',
        level: ChirpLogLevel.info,
      );
    } catch (e, stackTrace) {
      _logger.tx('Error sending Mesh Beacon: $e', level: ChirpLogLevel.error);
      _logger.tx('Stack trace: $stackTrace', level: ChirpLogLevel.error);
      rethrow;
    }
  }

  void _ensureOpen() {
    if (_closed) {
      throw StateError('Mesh transport is closed');
    }
  }

  void _releaseContext(IvUpdateTxContext? context) {
    if (context != null) {
      unawaited(
        context.release().catchError((Object error, StackTrace stackTrace) {
          _logger.error('Failed to finish IV transition: $error');
          _logger.error('Stack trace: $stackTrace');
        }),
      );
    }
  }

  /// The coordinator shared by every proxy in this network context.
  IvUpdateManager get ivUpdateManager => _ivUpdateManager;

  /// Number of messages that wait in the send queue because a segmented transaction to the same destination is active.
  int get queueSize => _messageQueue.length;

  /// Number of segmented transactions that are waiting for an acknowledgment.
  int get activeTransactionCount => _activeTx.length;

  /// Cancel all active transactions and clear the message queue.
  /// This should be called when the proxy connection is being closed
  /// to prevent retransmit attempts on a closed channel.
  void cancelAllTransactions() {
    _closed = true;
    _unregisterFromNetwork();
    unawaited(_ivStateSubscription?.cancel());
    _ivStateSubscription = null;
    _logger.debug('Cancelling all active transactions and clearing queue');

    // Cancel all active transaction timers
    for (final entry in _activeTx.entries) {
      entry.value.timer?.cancel();
      _releaseContext(entry.value.context);
      _logger.tx('Cancelled TX: ${entry.key}');
    }
    _activeTx.clear();
    _pendingTx.clear();

    // Clear the message queue
    _messageQueue.clear();

    // Cancel all lower transport layer timers (SAR ACK, SAR Discard)
    lowerTransportLayer.dispose();

    // Reset queue processing state
    _isProcessingQueue = false;
  }
}

class _SourceSendQueue {
  final Map<int, Future<void>> _chains = {};

  _SourceSendBurst enqueue({required int src, required Future<List<Future<void>>> Function() submit}) {
    final submitted = Completer<void>();
    final sent = Completer<void>();
    final previous = _chains[src] ?? Future<void>.value();

    final sourceJob = previous.then((_) async {
      try {
        final sendFutures = await submit();
        submitted.complete();
        unawaited(
          Future.wait<void>(sendFutures).then(
            (_) {
              sent.complete();
            },
            onError: (Object e, StackTrace stackTrace) {
              sent.completeError(e, stackTrace);
            },
          ),
        );
      } catch (e, stackTrace) {
        submitted.completeError(e, stackTrace);
        sent.completeError(e, stackTrace);
      }
    });

    final chain = sourceJob.then((_) {}, onError: (_) {});
    _chains[src] = chain;
    unawaited(
      chain.whenComplete(() {
        if (_chains[src] == chain) {
          _chains.remove(src);
        }
      }),
    );

    return _SourceSendBurst(submitted: submitted.future, sent: sent.future);
  }
}

class _SourceSendBurst {
  _SourceSendBurst({required this.submitted, required this.sent});
  final Future<void> submitted;
  final Future<void> sent;
}

/// Simple TX state for tracking retransmissions
class _TxState {
  _TxState({
    required this.message,
    required this.context,
    required this.src,
    required this.dst,
    required this.seqZero,
    required this.ttl,
    required this.segmentCount,
    required this.missingSegments,
  });
  final Message message;
  final IvUpdateTxContext context;
  final int src;
  final int dst;
  final int seqZero;
  final int ttl;
  final int segmentCount;
  List<int> missingSegments;
  int attempts = 0;
  bool retransmitPending = false;
  Timer? timer;
}

/// Internal class to hold queued messages
class _QueuedMessage {
  _QueuedMessage({required this.message, required this.needsTracking, this.supersedeKey}) : queuedAt = clock.now();
  Message message;
  bool needsTracking;
  final Object? supersedeKey;
  final DateTime queuedAt;
}

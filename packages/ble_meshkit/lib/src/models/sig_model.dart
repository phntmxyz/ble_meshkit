/// Base class for SIG defined mesh models
abstract class MeshModel {
  /// Creates a model with the given [modelId] and empty bindings, subscriptions and scenes.
  MeshModel(this.modelId);

  /// Model ID of this model, either a 16-bit SIG model ID or a vendor model ID.
  final int modelId;

  /// Indexes of the application keys bound to this model.
  final List<int> boundAppKeyIndexes = [];

  /// Application keys bound to this model, keyed by application key index.
  final Map<int, String> boundAppKeys = {};

  /// Addresses this model is subscribed to.
  final List<int> subscriptionAddresses = [];

  /// Label UUIDs of the virtual addresses this model is subscribed to, as strings.
  final List<String> labelUuids = []; // Using String instead of UUID
  /// Publication state of this model, or null when the model does not publish.
  PublicationSettings? publicationSettings;

  /// Number of the scene that is currently active on this model.
  int currentScene = 0;

  /// Number of the scene this model is transitioning to.
  int targetScene = 0;

  /// Numbers of the scenes stored on this model.
  final List<int> sceneNumbers = [];

  /// Removes a bound application key index from the model
  void removeBoundAppKeyIndex(int appKeyIndex) {
    if (boundAppKeyIndexes.contains(appKeyIndex)) {
      boundAppKeyIndexes.remove(appKeyIndex);
    }
  }

  /// Sets the publication settings for the model
  void setPublicationStatus(
    int publishAddress,
    String? labelUuid,
    int appKeyIndex,
    bool credentialFlag,
    int publishTtl,
    int publicationSteps,
    int publicationResolution,
    int publishRetransmitCount,
    int publishRetransmitIntervalSteps,
  ) {
    if (publishAddress != 0x0000) {
      publicationSettings = PublicationSettings(
        publishAddress,
        labelUuid,
        appKeyIndex,
        credentialFlag,
        publishTtl,
        publicationSteps,
        publicationResolution,
        publishRetransmitCount,
        publishRetransmitIntervalSteps,
      );
    } else {
      publicationSettings = null;
    }
  }

  /// Updates the existing publication settings for the model
  void updatePublicationStatus(
    int publishAddress,
    int appKeyIndex,
    bool credentialFlag,
    int publishTtl,
    int publicationSteps,
    int publicationResolution,
    int publishRetransmitCount,
    int publishRetransmitIntervalSteps,
  ) {
    if (publicationSettings != null) {
      publicationSettings!.publishAddress = publishAddress;
      if (publishAddress < 0x8000 || publishAddress > 0xBFFF) {
        publicationSettings!.labelUuid = null;
      }
      publicationSettings!.appKeyIndex = appKeyIndex;
      publicationSettings!.credentialFlag = credentialFlag;
      publicationSettings!.publishTtl = publishTtl;
      publicationSettings!.publicationSteps = publicationSteps;
      publicationSettings!.publicationResolution = publicationResolution;
      publicationSettings!.publishRetransmitCount = publishRetransmitCount;
      publicationSettings!.publishRetransmitIntervalSteps = publishRetransmitIntervalSteps;
    }
  }

  /// Adds a subscription address to the model
  void addSubscriptionAddress(int subscriptionAddress) {
    if (!subscriptionAddresses.contains(subscriptionAddress)) {
      subscriptionAddresses.add(subscriptionAddress);
    }
  }

  /// Adds a subscription address with label UUID to the model
  void addSubscriptionAddressWithLabel(String labelUuid, int address) {
    if (!labelUuids.contains(labelUuid)) {
      labelUuids.add(labelUuid);
    }

    if (!subscriptionAddresses.contains(address)) {
      subscriptionAddresses.add(address);
    }
  }

  /// Removes a subscription address from the model
  void removeSubscriptionAddress(int address) {
    subscriptionAddresses.remove(address);
  }

  /// Removes a subscription address and its label UUID from the model
  void removeSubscriptionAddressWithLabel(String labelUuid, int address) {
    labelUuids.remove(labelUuid);
    removeSubscriptionAddress(address);
  }

  /// Removes all subscription addresses from the model
  void removeAllSubscriptionAddresses() {
    labelUuids.clear();
    subscriptionAddresses.clear();
  }

  /// Overwrites existing subscription addresses with a new address
  void overwriteSubscriptionAddress(int subscriptionAddress) {
    subscriptionAddresses.clear();
    addSubscriptionAddress(subscriptionAddress);
  }

  /// Overwrites existing subscription addresses with a new address and label UUID
  void overwriteSubscriptionAddressWithLabel(String labelUuid, int address) {
    labelUuids.clear();
    addSubscriptionAddressWithLabel(labelUuid, address);
    overwriteSubscriptionAddress(address);
  }

  /// Updates the complete list of subscription addresses
  void updateSubscriptionAddressesList(List<int> addresses) {
    subscriptionAddresses.clear();
    subscriptionAddresses.addAll(addresses);
  }
}

/// Publication settings for a mesh model
class PublicationSettings {
  /// Creates publication settings from the values of a Config Model Publication Status.
  PublicationSettings(
    this.publishAddress,
    this.labelUuid,
    this.appKeyIndex,
    this.credentialFlag,
    this.publishTtl,
    this.publicationSteps,
    this.publicationResolution,
    this.publishRetransmitCount,
    this.publishRetransmitIntervalSteps,
  );

  /// Address the model publishes to.
  int publishAddress;

  /// Label UUID when [publishAddress] is a virtual address, otherwise null.
  String? labelUuid;

  /// Index of the application key used to encrypt published messages.
  int appKeyIndex;

  /// Whether published messages use friendship security credentials instead of the master credentials.
  bool credentialFlag;

  /// TTL of published messages.
  int publishTtl;

  /// Number of steps of the publish period, to be multiplied with [publicationResolution].
  int publicationSteps;

  /// Resolution of one step of the publish period.
  int publicationResolution;

  /// Number of times a published message is retransmitted.
  int publishRetransmitCount;

  /// Number of steps between two retransmissions of a published message.
  int publishRetransmitIntervalSteps;
}

/// Base class for SIG defined mesh models
abstract class SigModel extends MeshModel {
  /// Creates a SIG model with the given [modelId].
  SigModel(super.modelId);

  /// Returns the Bluetooth SIG defined model name
  String get modelName;
}

/// Generic named SIG model – used for all standard models that don't require
/// custom behaviour beyond a human-readable name.
class NamedSigModel extends SigModel {
  /// Creates a model with the given [modelId] that is reported under [modelName].
  NamedSigModel(super.modelId, this.modelName);

  @override
  final String modelName;
}

/// Fallback for a SIG model ID that has no entry in the model parser.
///
/// [modelName] is the model ID as a four digit hexadecimal number.
class UnknownModel extends SigModel {
  /// Creates a model for the unrecognised [modelId].
  UnknownModel(super.modelId);

  @override
  String get modelName => '0x${modelId.toRadixString(16).toUpperCase().padLeft(4, '0')}';
}

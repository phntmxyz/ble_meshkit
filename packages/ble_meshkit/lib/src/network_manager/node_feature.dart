/// The state of a node feature.
///
/// One of [NodeFeatures.disabled], [NodeFeatures.enabled], [NodeFeatures.unsupported] or [NodeFeatures.unknown].
typedef FeatureState = int;

/// The feature states of a node: relay, proxy, friend, low power and directed forwarding.
///
/// The states are read from and written to a feature bit field where bit 0 is relay, bit 1 proxy, bit 2 friend,
/// bit 3 low power and bit 4 directed forwarding.
class NodeFeatures {
  /// Creates a NodeFeatures object from a 16-bit feature value
  ///
  /// [feature] 16-bit feature value
  NodeFeatures({required int feature}) {
    _setFeaturesFromByte(feature);
  }

  /// Creates a NodeFeatures object from a JSON map
  factory NodeFeatures.fromJson(Map<String, dynamic> json) {
    final features = NodeFeatures(feature: (json['feature'] as num).toInt());
    return features;
  }
  // Feature states
  /// The feature is supported and switched off.
  static const FeatureState disabled = 0;

  /// The feature is supported and switched on.
  static const FeatureState enabled = 1;

  /// The feature is not supported by the node.
  static const FeatureState unsupported = 2;

  /// The state of the feature is not known.
  static const FeatureState unknown = 3;

  /// State of the directed forwarding feature.
  late int directedForwarding;

  /// State of the friend feature.
  late int friend;

  /// State of the low power feature.
  late int lowPower;

  /// State of the proxy feature.
  late int proxy;

  /// State of the relay feature.
  late int relay;

  /// Converts the node features to a JSON map
  Map<String, dynamic> toJson() {
    return {'feature': toBytes()};
  }

  /// Whether the node supports directed forwarding, that is its state is not [unsupported].
  bool isDirectedForwardingSupported() => _isFeatureSupported(directedForwarding);

  /// Whether the node supports the friend feature, that is its state is not [unsupported].
  bool isFriendFeatureSupported() => _isFeatureSupported(friend);

  /// Whether the node supports the low power feature, that is its state is not [unsupported].
  bool isLowPowerFeatureSupported() => _isFeatureSupported(lowPower);

  /// Whether the node supports the proxy feature, that is its state is not [unsupported].
  bool isProxyFeatureSupported() => _isFeatureSupported(proxy);

  /// Whether the node supports the relay feature, that is its state is not [unsupported].
  bool isRelayFeatureSupported() => _isFeatureSupported(relay);

  bool _isFeatureSupported(int feature) => switch (feature) {
    unsupported => false,
    _ => true,
  };

  void _setFeaturesFromByte(int feature) {
    directedForwarding = getDirectedForwardingFeature(feature);
    friend = getFriendFeature(feature);
    lowPower = getLowPowerFeature(feature);
    proxy = getProxyFeature(feature);
    relay = getRelayFeature(feature);
  }

  /// Packs the features into a feature bit field.
  ///
  /// Only the lowest bit of each feature state is used, bit 0 is relay and bit 4 directed forwarding.
  int toBytes() {
    int bitValue(int feature) => feature & 0x01;

    int features = bitValue(directedForwarding) << 4;
    features = features | bitValue(lowPower) << 3;
    features = features | bitValue(friend) << 2;
    features = features | bitValue(proxy) << 1;
    features = features | bitValue(relay);
    return features;
  }

  @override
  String toString() {
    return 'NodeFeatures(directedForwarding: $directedForwarding, friend: $friend, lowPower: $lowPower, proxy: $proxy, relay: $relay)';
  }

  /// Returns the directed forwarding feature state value
  ///
  /// [feature] 16-bit feature value
  static int getDirectedForwardingFeature(int feature) {
    return (feature >> 4) & 1;
  }

  /// Checks if directed forwarding feature is supported by node
  ///
  /// [feature] 16-bit feature value
  static bool supportsDirectedForwardingFeature(int feature) {
    return (feature & (1 << 4)) > 0;
  }

  /// Returns the relay feature state value
  ///
  /// [feature] 16-bit feature value
  static int getRelayFeature(int feature) {
    return feature & 1;
  }

  /// Returns the proxy feature state value
  ///
  /// [feature] 16-bit feature value
  static int getProxyFeature(int feature) {
    return (feature >> 1) & 1;
  }

  /// Returns the friend feature state value
  ///
  /// [feature] 16-bit feature value
  static int getFriendFeature(int feature) {
    return (feature >> 2) & 1;
  }

  /// Returns the low power feature state value
  ///
  /// [feature] 16-bit feature value
  static int getLowPowerFeature(int feature) {
    return (feature >> 3) & 1;
  }

  /// Checks if relay feature is supported by node
  ///
  /// [feature] 16-bit feature value
  /// Returns true if relay bit = 1 and false if relay bit = 0
  static bool supportsRelayFeature(int feature) {
    return (feature & (1 << 0)) > 0;
  }

  /// Checks if proxy feature is supported by node
  ///
  /// [feature] 16-bit feature value
  /// Returns true if proxy bit = 1 and false if proxy bit = 0
  static bool supportsProxyFeature(int feature) {
    return (feature & (1 << 1)) > 0;
  }

  /// Checks if friend feature is supported by node
  ///
  /// [feature] 16-bit feature value
  /// Returns true if friend bit = 1 and false if friend bit = 0
  static bool supportsFriendFeature(int feature) {
    return (feature & (1 << 2)) > 0;
  }

  /// Checks if low power feature is supported by node
  ///
  /// [feature] 16-bit feature value
  /// Returns true if low power bit = 1 and false if low power bit = 0
  static bool supportsLowPowerFeature(int feature) {
    return (feature & (1 << 3)) > 0;
  }
}

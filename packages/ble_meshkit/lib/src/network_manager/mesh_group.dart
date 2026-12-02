/// Reserved fixed group address used by the app as a transient broadcast
/// target for the current multi-selection. Excluded from
/// [MeshNetworkManager.createGroup] allocation so user groups never collide.
const int kMultiSelectGroupAddress = 0xFEFF;

/// The all-nodes fixed group address — every mesh node receives messages
/// addressed to it without any subscription.
const int kAllNodesGroupAddress = 0xFFFF;

/// Represents a Bluetooth Mesh group.
///
/// Fixed group addresses (0xC000–0xFEFF) are used for standard group
/// communication. Virtual addresses (0x8000–0xBFFF) are derived from a
/// 128-bit Label UUID, providing cryptographic uniqueness even when two
/// virtual groups hash to the same 16-bit address.
///
/// [meshUuid] links the group to its mesh network, preparing the model for
/// multi-network support even though only a single network is used today.
class MeshGroup {
  /// Creates a group with [address] and [name].
  const MeshGroup({required this.address, required this.name, this.meshUuid, this.addressLabel});

  /// Restores a group from its stored JSON.
  factory MeshGroup.fromJson(Map<String, dynamic> json) => MeshGroup(
    address: json['address'] as int,
    name: json['name'] as String,
    meshUuid: json['meshUuid'] as String?,
    addressLabel: json['addressLabel'] as String?,
  );

  /// The 16-bit group address used for mesh communication.
  ///
  /// - Fixed group range: 0xC000–0xFEFF
  /// - Virtual address range: 0x8000–0xBFFF (derived from [addressLabel])
  final int address;

  /// Human-readable name for this group.
  final String name;

  /// UUID of the mesh network this group belongs to.
  ///
  /// Currently nullable because a single network is used and no network UUID
  /// is persisted yet. Set when multi-network support is introduced.
  final String? meshUuid;

  /// Label UUID for virtual addresses; `null` for fixed group addresses.
  ///
  /// When present, [address] is the 16-bit hash of this UUID and
  /// `Config Model Subscription Virtual Address Add` must be used instead of
  /// the regular subscription add opcode.
  final String? addressLabel;

  /// Whether this is a virtual address group (derived from [addressLabel]).
  bool get isVirtual => addressLabel != null;

  /// Returns a copy of the group with the given values replaced.
  MeshGroup copyWith({int? address, String? name, String? meshUuid, String? addressLabel}) {
    return MeshGroup(
      address: address ?? this.address,
      name: name ?? this.name,
      meshUuid: meshUuid ?? this.meshUuid,
      addressLabel: addressLabel ?? this.addressLabel,
    );
  }

  /// Converts the group to a JSON map; [meshUuid] and [addressLabel] are only written when set.
  Map<String, dynamic> toJson() => {
    'address': address,
    'name': name,
    if (meshUuid != null) 'meshUuid': meshUuid,
    if (addressLabel != null) 'addressLabel': addressLabel,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is MeshGroup && other.address == address && other.meshUuid == meshUuid;

  @override
  int get hashCode => Object.hash(address, meshUuid);

  @override
  String toString() =>
      'MeshGroup{address: 0x${address.toRadixString(16).toUpperCase().padLeft(4, '0')}, name: $name'
      '${isVirtual ? ', virtual' : ''}'
      '${meshUuid != null ? ', meshUuid: $meshUuid' : ''}}';
}

/// Class definition of a Provisioner of mesh network
// todo we probably have to use this class in the future
class Provisioner {
  /// Creates a provisioner of the network [meshUuid] identified by [provisionerUuid].
  ///
  /// The range lists default to empty and [globalTtl] to 5.
  Provisioner({
    required this.meshUuid,
    required this.provisionerUuid,
    this.provisionerName = 'nRF Mesh Provisioner',
    List<AllocatedUnicastRange>? allocatedUnicastRanges,
    List<AllocatedGroupRange>? allocatedGroupRanges,
    List<AllocatedSceneRange>? allocatedSceneRanges,
    this.provisionerAddress,
    this.globalTtl = 5,
    this.lastSelected = false,
  }) : allocatedUnicastRanges = allocatedUnicastRanges ?? [],
       allocatedGroupRanges = allocatedGroupRanges ?? [],
       allocatedSceneRanges = allocatedSceneRanges ?? [];

  /// UUID of the mesh network the provisioner belongs to.
  String meshUuid;

  /// UUID that identifies the provisioner.
  String provisionerUuid;

  /// Human-readable name of the provisioner.
  String provisionerName;

  /// Unicast address ranges the provisioner may assign to nodes, sorted by low address.
  List<AllocatedUnicastRange> allocatedUnicastRanges;

  /// Group address ranges the provisioner may use, sorted by low address.
  List<AllocatedGroupRange> allocatedGroupRanges;

  /// Scene number ranges the provisioner may use, sorted by low address.
  List<AllocatedSceneRange> allocatedSceneRanges;

  /// Unicast address of the provisioner's own node; `null` while none is assigned.
  int? provisionerAddress;

  /// Default TTL the provisioner uses for messages, 0 to 127.
  int globalTtl;

  /// Whether this provisioner was the last one selected by the user.
  bool lastSelected;

  /// Returns true if the provisioner is allowed to configure the network
  bool supportsConfiguration() {
    return provisionerAddress != null;
  }

  /// Set provisioner address
  /// Throws if address is not a valid unicast address (0x0001-0x7FFF)
  void setProvisionerAddress(int? address) {
    if (address != null && (address < 0x0001 || address > 0x7FFF)) {
      throw ArgumentError('Unicast address must range between 0x0001 to 0x7FFF.');
    }
    provisionerAddress = address;
  }

  /// Set the TTL of the provisioner
  /// Throws if TTL is not between 0-127
  void setGlobalTtl(int ttl) {
    if (ttl < 0 || ttl > 127) {
      throw ArgumentError('Invalid ttl, ttl must range from 0 - 127');
    }
    globalTtl = ttl;
  }

  /// Add a range to the provisioner
  bool addRange(Range range) {
    if (range is AllocatedUnicastRange) {
      allocatedUnicastRanges.add(range);
      allocatedUnicastRanges.sort((a, b) => a.lowAddress.compareTo(b.lowAddress));
      return true;
    } else if (range is AllocatedGroupRange) {
      allocatedGroupRanges.add(range);
      allocatedGroupRanges.sort((a, b) => a.lowAddress.compareTo(b.lowAddress));
      return true;
    } else if (range is AllocatedSceneRange) {
      allocatedSceneRanges.add(range);
      allocatedSceneRanges.sort((a, b) => a.lowAddress.compareTo(b.lowAddress));
      return true;
    }
    return false;
  }

  /// Remove a range from the provisioner
  bool removeRange(Range range) {
    if (range is AllocatedUnicastRange) {
      return allocatedUnicastRanges.remove(range);
    } else if (range is AllocatedGroupRange) {
      return allocatedGroupRanges.remove(range);
    } else if (range is AllocatedSceneRange) {
      return allocatedSceneRanges.remove(range);
    }
    return false;
  }

  /// Checks if a given Unicast Address is within an allocated unicast address range
  bool isAddressWithinAllocatedRange(int? address) {
    if (address == null) return true;

    if (address < 0x0001 || address > 0x7FFF) {
      throw ArgumentError('Unicast address must range from 0x0001 - 0x7FFF');
    }

    for (final range in allocatedUnicastRanges) {
      if (address >= range.lowAddress && address <= range.highAddress) {
        return true;
      }
    }
    return false;
  }
}

/// Base class for address ranges
abstract class Range {
  /// Lowest address of the range, inclusive.
  int get lowAddress;

  /// Highest address of the range, inclusive.
  int get highAddress;

  /// Whether this range shares at least one address with [other].
  bool overlaps(Range other) {
    return !(highAddress < other.lowAddress || lowAddress > other.highAddress);
  }
}

/// A range of unicast addresses a provisioner may assign to nodes.
class AllocatedUnicastRange extends Range {
  /// Creates a range from [lowAddress] to [highAddress], both inclusive.
  AllocatedUnicastRange(this.lowAddress, this.highAddress);
  @override
  final int lowAddress;
  @override
  final int highAddress;
}

/// A range of group addresses a provisioner may use.
class AllocatedGroupRange extends Range {
  /// Creates a range from [lowAddress] to [highAddress], both inclusive.
  AllocatedGroupRange(this.lowAddress, this.highAddress);
  @override
  final int lowAddress;
  @override
  final int highAddress;
}

/// A range of scene numbers a provisioner may use.
class AllocatedSceneRange extends Range {
  /// Creates a range from [lowAddress] to [highAddress], both inclusive.
  AllocatedSceneRange(this.lowAddress, this.highAddress);
  @override
  final int lowAddress;
  @override
  final int highAddress;
}

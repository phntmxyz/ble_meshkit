/// Routing policy for node configuration and access messages.
enum MeshProxyRoute {
  automatic('Automatic', 'Prefer a ready direct link, otherwise use the active proxy.'),
  direct('Direct only', 'Require a ready connection to the destination node. No fallback.'),
  pinned('Pinned proxy', 'Always transmit through the chosen proxy. No fallback.');

  const MeshProxyRoute(this.label, this.description);
  final String label;
  final String description;
}

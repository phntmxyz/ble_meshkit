import 'dart:async';

import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/discovery/discovery_page.dart';
import 'package:ble_meshkit_example/network/network_page.dart';
import 'package:ble_meshkit_example/nodes/nodes_page.dart';
import 'package:ble_meshkit_example/traffic/traffic_page.dart';
import 'package:material_ui/material_ui.dart';

/// A standard Bluetooth Mesh workspace with a transport-independent UI.
class BleMeshKitApp extends StatefulWidget {
  const BleMeshKitApp({super.key, required this.controller});

  final MeshController controller;

  @override
  State<BleMeshKitApp> createState() => _BleMeshKitAppState();
}

class _BleMeshKitAppState extends State<BleMeshKitApp> {
  int _page = 0;

  static const _destinations = [
    NavigationDestination(icon: Icon(Icons.radar_outlined), selectedIcon: Icon(Icons.radar), label: 'Discover'),
    NavigationDestination(icon: Icon(Icons.hub_outlined), selectedIcon: Icon(Icons.hub), label: 'Nodes'),
    NavigationDestination(icon: Icon(Icons.public_outlined), selectedIcon: Icon(Icons.public), label: 'Network'),
    NavigationDestination(icon: Icon(Icons.terminal_outlined), selectedIcon: Icon(Icons.terminal), label: 'Traffic'),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF52D8ED),
      brightness: Brightness.dark,
    ).copyWith(primary: const Color(0xFF67E8F9), secondary: const Color(0xFFC0A4FF), surface: const Color(0xFF151D2A));
    return MaterialApp(
      title: 'BLE Mesh Kit',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: const Color(0xFF0B111B),
        cardTheme: CardThemeData(
          color: scheme.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          helperMaxLines: 4,
          errorMaxLines: 4,
          filled: true,
          fillColor: const Color(0xFF0F1723),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
        dividerTheme: DividerThemeData(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      home: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 900;
            return Scaffold(
              appBar: _buildAppBar(context, wide),
              body: SafeArea(
                child: Column(
                  children: [
                    if (widget.controller.busy) ...[
                      const LinearProgressIndicator(minHeight: 2),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        child: Text(
                          widget.controller.activeAction ?? 'Working…',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    if (widget.controller.lastError != null) _buildError(context),
                    Expanded(
                      child: Row(
                        children: [
                          if (wide) ...[
                            NavigationRail(
                              backgroundColor: const Color(0xFF0B111B),
                              selectedIndex: _page,
                              onDestinationSelected: (index) => setState(() => _page = index),
                              labelType: NavigationRailLabelType.all,
                              groupAlignment: -0.85,
                              destinations: [
                                for (final destination in _destinations)
                                  NavigationRailDestination(
                                    icon: destination.icon,
                                    selectedIcon: destination.selectedIcon,
                                    label: Text(destination.label),
                                  ),
                              ],
                            ),
                            const VerticalDivider(width: 1),
                          ],
                          Expanded(
                            child: IndexedStack(
                              index: _page,
                              children: [
                                DiscoveryPage(controller: widget.controller),
                                NodesPage(controller: widget.controller),
                                NetworkPage(controller: widget.controller),
                                TrafficPage(store: widget.controller.traffic),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              bottomNavigationBar: wide
                  ? null
                  : NavigationBar(
                      selectedIndex: _page,
                      onDestinationSelected: (index) => setState(() => _page = index),
                      destinations: _destinations,
                    ),
            );
          },
        ),
      ),
    );
  }

  AppBar _buildAppBar(BuildContext context, bool wide) {
    final controller = widget.controller;
    final connected = controller.proxies.where((proxy) => proxy.isReady).toList();
    return AppBar(
      backgroundColor: const Color(0xFF0B111B),
      surfaceTintColor: Colors.transparent,
      title: Row(
        children: [
          const Icon(Icons.blur_on, color: Color(0xFF67E8F9)),
          const SizedBox(width: 10),
          const Flexible(
            child: Text(
              'BLE Mesh Kit',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          if (wide) ...[
            const SizedBox(width: 20),
            Text('SIG · PB-GATT · Proxy', style: Theme.of(context).textTheme.labelMedium),
          ],
        ],
      ),
      actions: [
        if (connected.isNotEmpty)
          PopupMenuButton<String>(
            tooltip: 'Active proxy',
            onSelected: controller.selectProxy,
            itemBuilder: (context) => [
              for (final proxy in connected)
                CheckedPopupMenuItem(
                  value: proxy.id,
                  checked: proxy.id == controller.activeProxyId,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(proxy.name),
                      Text(proxy.id, style: Theme.of(context).textTheme.labelSmall),
                    ],
                  ),
                ),
            ],
            icon: const Icon(Icons.bluetooth_connected),
          ),
        Padding(
          padding: const EdgeInsets.only(right: 16),
          child: Tooltip(
            message: 'Bluetooth: ${controller.adapterState.name} · ${connected.length} connected proxies',
            child: Chip(
              avatar: Icon(controller.hasProxy ? Icons.link : Icons.link_off, size: 16),
              label: Text(controller.hasProxy ? 'Proxy online' : 'Offline'),
              side: BorderSide.none,
              visualDensity: VisualDensity.compact,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildError(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.errorContainer,
      padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: scheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(widget.controller.lastError!, style: TextStyle(color: scheme.onErrorContainer)),
          ),
          IconButton(onPressed: widget.controller.clearError, icon: const Icon(Icons.close), tooltip: 'Dismiss error'),
        ],
      ),
    );
  }

  @override
  void dispose() {
    unawaited(widget.controller.close());
    super.dispose();
  }
}

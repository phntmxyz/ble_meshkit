import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/core/mesh_proxy_route.dart';
import 'package:ble_meshkit_example/shared/app_panel.dart';
import 'package:material_ui/material_ui.dart';

/// Makes the transmission route explicit, including unavailable pinned links.
class ProxyRoutePanel extends StatelessWidget {
  const ProxyRoutePanel({super.key, required this.controller});
  final MeshController controller;

  @override
  Widget build(BuildContext context) {
    final pinned = controller.pinnedProxyId;
    final links = controller.proxies;
    return AppPanel(
      title: 'Command route',
      subtitle: controller.proxyRoute.description,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final route in MeshProxyRoute.values)
                ChoiceChip(
                  label: Text(route.label),
                  selected: controller.proxyRoute == route,
                  onSelected: controller.busy ? null : (_) => controller.setProxyRoute(route),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (controller.proxyRoute == MeshProxyRoute.pinned)
            DropdownButtonFormField<String>(
              key: ValueKey(pinned),
              initialValue: pinned,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Transmit through proxy'),
              items: [
                for (final link in links)
                  DropdownMenuItem(
                    value: link.id,
                    child: Text(
                      '${link.label}${link.isReady ? '' : ' · not ready'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (pinned != null && !links.any((link) => link.id == pinned))
                  DropdownMenuItem(
                    value: pinned,
                    child: Text('$pinned · disconnected', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: controller.busy
                  ? null
                  : (id) {
                      if (id != null) {
                        controller.setProxyRoute(MeshProxyRoute.pinned, proxyId: id);
                      }
                    },
            )
          else
            Text('Active proxy: ${controller.activeProxy?.label ?? 'none'}'),
          const SizedBox(height: 8),
          const Text(
            'Applies to setup, node configuration, SIG and raw commands. Responses may arrive through any connected '
            'proxy.',
          ),
        ],
      ),
    );
  }
}

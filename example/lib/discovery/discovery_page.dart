import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/bearer/discovered_mesh_device.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/discovery/provisioning_address_dialog.dart';
import 'package:ble_meshkit_example/shared/app_empty_state.dart';
import 'package:ble_meshkit_example/shared/app_page.dart';
import 'package:ble_meshkit_example/shared/app_panel.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:material_ui/material_ui.dart';

/// Discovers standard provisioning and proxy services without vendor filtering.
class DiscoveryPage extends StatelessWidget {
  const DiscoveryPage({super.key, required this.controller});

  final MeshController controller;

  @override
  Widget build(BuildContext context) {
    final devices = controller.discoveries;
    return AppPage(
      title: 'Find your mesh.',
      description:
          'Discover standard Mesh Provisioning and Mesh Proxy services. No vendor commands or private session.',
      action: FilledButton.icon(
        onPressed: !controller.initialized || (controller.busy && !controller.scanning)
            ? null
            : controller.scanning
            ? controller.stopScan
            : controller.startScan,
        icon: Icon(controller.scanning ? Icons.stop : Icons.radar),
        label: Text(controller.scanning ? 'Stop scanning' : 'Scan for devices'),
      ),
      children: [
        if (!controller.initialized) const AppPanel(title: 'Opening the local mesh', child: LinearProgressIndicator()),
        if (controller.busy)
          AppPanel(
            title: 'Operation in progress',
            subtitle: controller.activeAction,
            child: const LinearProgressIndicator(),
          ),
        if (controller.provisioningStep != null)
          AppPanel(
            title: 'Provisioning · PB-GATT',
            subtitle: 'No OOB authentication. Devices requiring OOB are not supported by this example app.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_stepLabel(controller.provisioningStep!), style: Theme.of(context).textTheme.titleLarge),
                if (controller.provisioningCapabilities != null) ...[
                  const SizedBox(height: 8),
                  Text('${controller.provisioningCapabilities!.numberOfElements} elements reported by device'),
                  if (controller.provisioningAddress != null)
                    Text(
                      'Requested element addresses: ${meshHex(controller.provisioningAddress!)}–'
                      '${meshHex(_lastRequestedAddress(controller))}',
                    ),
                ],
              ],
            ),
          ),
        AppPanel(
          title: 'Nearby devices',
          subtitle: '${devices.length} standard mesh advertisements · Bluetooth ${controller.adapterState.name}',
          child: devices.isEmpty
              ? AppEmptyState(
                  icon: Icons.radar,
                  title: controller.scanning ? 'Listening for mesh advertisements' : 'Ready to explore',
                  message:
                      'Enable Bluetooth, then scan. Unprovisioned devices use PB-GATT; existing nodes expose Proxy.',
                )
              : Column(
                  children: [
                    for (var index = 0; index < devices.length; index++) ...[
                      if (index != 0) const Divider(height: 32),
                      _DeviceRow(device: devices[index], controller: controller),
                    ],
                  ],
                ),
        ),
        if (controller.proxies.isNotEmpty)
          AppPanel(
            title: 'Proxy links',
            subtitle:
                'Choose the active proxy here. Nodes → Command route controls routing for setup, configuration and '
                'access messages.',
            child: Column(
              children: [
                for (final proxy in controller.proxies)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(proxy.isConnected ? Icons.bluetooth_connected : Icons.bluetooth_disabled),
                    title: Text(proxy.name),
                    subtitle: Text('${proxy.id} · ${proxy.isReady ? 'Ready' : 'Not ready'}'),
                    trailing: Wrap(
                      spacing: 8,
                      children: [
                        if (proxy.isReady)
                          TextButton(
                            onPressed: controller.busy ? null : () => controller.selectProxy(proxy.id),
                            child: Text(proxy.id == controller.activeProxyId ? 'Active' : 'Use'),
                          ),
                        IconButton(
                          tooltip: 'Disconnect proxy',
                          onPressed: controller.busy ? null : () => controller.disconnectProxy(proxy.id),
                          icon: const Icon(Icons.link_off),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({required this.device, required this.controller});

  final DiscoveredMeshDevice device;
  final MeshController controller;

  @override
  Widget build(BuildContext context) {
    final connected = controller.proxies.any((proxy) => proxy.id == device.id && proxy.isConnected);
    final registered = controller.network.isDeviceProvisioned(device.id);
    return LayoutBuilder(
      builder: (context, constraints) {
        final details = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              child: Icon(
                connected
                    ? Icons.bluetooth_connected
                    : device.supportsProvisioning
                    ? Icons.add_link
                    : Icons.router_outlined,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(device.name, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(device.id, style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (device.supportsProvisioning) const Chip(label: Text('PB-GATT')),
                      if (device.supportsProxy) const Chip(label: Text('Mesh Proxy')),
                      Chip(label: Text('${device.rssi} dBm')),
                    ],
                  ),
                  if (registered) ...[
                    const SizedBox(height: 8),
                    Text(
                      connected
                          ? 'Saved in this local mesh. Proxy GATT connected.'
                          : 'Saved in this local mesh. Connect proxy to check the current GATT services.',
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
        final actions = Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (device.supportsProvisioning)
              FilledButton.tonalIcon(
                onPressed: controller.busy || !controller.initialized || registered
                    ? null
                    : () => ProvisioningAddressDialog.show(context, controller: controller, device: device),
                icon: const Icon(Icons.add),
                label: const Text('Provision'),
              ),
            if (device.supportsProxy || registered)
              OutlinedButton.icon(
                onPressed: controller.busy || !controller.initialized || connected
                    ? null
                    : () => controller.connectProxy(device),
                icon: Icon(connected ? Icons.check : Icons.link),
                label: Text(connected ? 'Connected' : 'Connect proxy'),
              ),
          ],
        );
        if (constraints.maxWidth < 650) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [details, const SizedBox(height: 16), actions],
          );
        }
        return Row(
          children: [
            Expanded(child: details),
            const SizedBox(width: 16),
            actions,
          ],
        );
      },
    );
  }
}

int _lastRequestedAddress(MeshController controller) =>
    controller.provisioningAddress! + controller.provisioningCapabilities!.numberOfElements - 1;

/// Turns a step such as `sendPublicKey` into "Send public key".
String _stepLabel(ProvisioningStep step) {
  final words = step.name.replaceAllMapped(RegExp('[A-Z]'), (match) => ' ${match[0]!.toLowerCase()}');
  return '${words[0].toUpperCase()}${words.substring(1)}';
}

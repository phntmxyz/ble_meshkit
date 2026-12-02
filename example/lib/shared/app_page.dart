import 'package:material_ui/material_ui.dart';

/// Scrollable content surface shared by all workspaces.
class AppPage extends StatelessWidget {
  const AppPage({super.key, required this.title, required this.description, required this.children, this.action});

  final String title;
  final String description;
  final List<Widget> children;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 12 : 24),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1320),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('BLUETOOTH MESH', style: theme.textTheme.labelSmall?.copyWith(letterSpacing: 2)),
              const SizedBox(height: 12),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 24,
                runSpacing: 16,
                children: [
                  Text(title, style: theme.textTheme.headlineLarge),
                  if (action != null) action!,
                ],
              ),
              const SizedBox(height: 10),
              Text(description, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 28),
              for (var index = 0; index < children.length; index++) ...[
                if (index != 0) const SizedBox(height: 20),
                children[index],
              ],
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}

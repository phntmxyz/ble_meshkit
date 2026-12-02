import 'package:material_ui/material_ui.dart';

/// Compact readout for a value obtained from the real mesh network.
class AppMetric extends StatelessWidget {
  const AppMetric({super.key, required this.label, required this.value, this.caption, this.highlight = false});

  final String label;
  final String value;
  final String? caption;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 240,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: highlight ? theme.colorScheme.primary.withValues(alpha: 0.08) : theme.colorScheme.surface,
        border: Border.all(color: highlight ? theme.colorScheme.primary : theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelMedium),
          const SizedBox(height: 10),
          SelectableText(
            value,
            style: theme.textTheme.headlineSmall?.copyWith(fontFamily: 'monospace', fontWeight: FontWeight.w600),
          ),
          if (caption != null) ...[const SizedBox(height: 6), Text(caption!, style: theme.textTheme.bodySmall)],
        ],
      ),
    );
  }
}

import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:material_ui/material_ui.dart';

/// Edits binary states with switches and continuous integer ranges with sliders.
///
/// Numeric input remains available for exact values, including hexadecimal input.
class MeshValueInput extends StatelessWidget {
  const MeshValueInput({
    super.key,
    required this.controller,
    required this.label,
    required this.minimum,
    required this.maximum,
    this.showSlider = true,
    this.validator,
  });

  final TextEditingController controller;
  final String label;
  final int minimum;
  final int maximum;
  final bool showSlider;
  final FormFieldValidator<String>? validator;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, child) {
        final number = parseMeshNumber(value.text);
        if (minimum == 0 && maximum == 1) {
          return SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(label),
            subtitle: Text(number == 1 ? 'On · 1' : 'Off · 0'),
            value: number == 1,
            onChanged: (enabled) => controller.text = enabled ? '1' : '0',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              controller: controller,
              decoration: InputDecoration(labelText: label, helperText: '$minimum–$maximum · decimal or 0x hex'),
              autovalidateMode: AutovalidateMode.onUserInteraction,
              validator: validator ?? (value) => meshNumberValidator(value, minimum: minimum, maximum: maximum),
            ),
            if (showSlider)
              Slider(
                value: (number ?? minimum).clamp(minimum, maximum).toDouble(),
                min: minimum.toDouble(),
                max: maximum.toDouble(),
                divisions: maximum - minimum,
                label: number?.toString(),
                semanticFormatterCallback: (value) => '$label: ${value.round()}',
                onChanged: (value) => controller.text = value.round().toString(),
              ),
          ],
        );
      },
    );
  }
}

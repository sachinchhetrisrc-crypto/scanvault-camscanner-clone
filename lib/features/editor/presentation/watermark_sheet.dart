import 'package:material_ui/material_ui.dart';

import '../../../core/models/watermark_config.dart';

class WatermarkSheet extends StatefulWidget {
  const WatermarkSheet({super.key, required this.initial});

  final WatermarkConfig initial;

  @override
  State<WatermarkSheet> createState() => _WatermarkSheetState();
}

class _WatermarkSheetState extends State<WatermarkSheet> {
  late final TextEditingController _textCtrl;
  late WatermarkConfig _config;

  static const _colors = [
    0xFF00897B,
    0xFF1E293B,
    0xFFC62828,
    0xFF1565C0,
    0xFF6A1B9A,
  ];

  @override
  void initState() {
    super.initState();
    _config = widget.initial;
    _textCtrl = TextEditingController(text: _config.text);
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Custom Watermark',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const Spacer(),
                  Switch(
                    value: _config.enabled,
                    onChanged: (v) =>
                        setState(() => _config = _config.copyWith(enabled: v)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _textCtrl,
                decoration: const InputDecoration(
                  labelText: 'Watermark Text',
                  hintText: 'e.g. CONFIDENTIAL, DRAFT, FOR KYC ONLY',
                ),
                onChanged: (v) =>
                    setState(() => _config = _config.copyWith(text: v)),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Text('Color:  ', style: TextStyle(fontWeight: FontWeight.w600)),
                  ..._colors.map(
                    (c) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        onTap: () =>
                            setState(() => _config = _config.copyWith(colorValue: c)),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Color(c),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _config.colorValue == c
                                  ? Colors.tealAccent
                                  : Colors.grey.shade300,
                              width: _config.colorValue == c ? 3 : 1,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _LabeledSlider(
                label: 'Font Size: ${_config.fontSize.round()}',
                value: _config.fontSize,
                min: 14,
                max: 72,
                onChanged: (v) =>
                    setState(() => _config = _config.copyWith(fontSize: v)),
              ),
              _LabeledSlider(
                label: 'Opacity: ${(_config.opacity * 100).round()}%',
                value: _config.opacity,
                min: 0.05,
                max: 0.9,
                onChanged: (v) =>
                    setState(() => _config = _config.copyWith(opacity: v)),
              ),
              _LabeledSlider(
                label: 'Angle: ${_config.rotationDeg.round()}°',
                value: _config.rotationDeg,
                min: -90,
                max: 90,
                onChanged: (v) =>
                    setState(() => _config = _config.copyWith(rotationDeg: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Tiled Layout'),
                subtitle: const Text('Repeat across the whole page'),
                value: _config.tiled,
                onChanged: (v) =>
                    setState(() => _config = _config.copyWith(tiled: v)),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop<WatermarkConfig>(
                        _config.copyWith(enabled: false),
                      ),
                      child: const Text('Remove'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop<WatermarkConfig>(
                        _config.copyWith(
                          enabled: true,
                          text: _textCtrl.text.trim(),
                        ),
                      ),
                      child: const Text('Apply Watermark'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LabeledSlider extends StatelessWidget {
  const _LabeledSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        Slider(value: value, min: min, max: max, onChanged: onChanged),
      ],
    );
  }
}

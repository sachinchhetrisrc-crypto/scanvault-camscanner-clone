import 'package:material_ui/material_ui.dart';

import '../../../core/models/page_setup.dart';

class PageSetupSheet extends StatefulWidget {
  const PageSetupSheet({super.key, required this.initial});

  final PageSetup initial;

  @override
  State<PageSetupSheet> createState() => _PageSetupSheetState();
}

class _PageSetupSheetState extends State<PageSetupSheet> {
  late PageSetup _setup;

  @override
  void initState() {
    super.initState();
    _setup = widget.initial;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PDF Page Setup',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 16),
              const Text('Page Size', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: PageSizePreset.values.map((preset) {
                  return ChoiceChip(
                    label: Text(preset.label),
                    selected: _setup.sizePreset == preset,
                    onSelected: (_) =>
                        setState(() => _setup = _setup.copyWith(sizePreset: preset)),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              const Text('Orientation', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              SegmentedButton<PageOrientation>(
                segments: const [
                  ButtonSegment(
                    value: PageOrientation.portrait,
                    icon: Icon(Icons.crop_portrait_rounded),
                    label: Text('Portrait'),
                  ),
                  ButtonSegment(
                    value: PageOrientation.landscape,
                    icon: Icon(Icons.crop_landscape_rounded),
                    label: Text('Landscape'),
                  ),
                ],
                selected: {_setup.orientation},
                onSelectionChanged: (s) =>
                    setState(() => _setup = _setup.copyWith(orientation: s.first)),
              ),
              const SizedBox(height: 16),
              const Text(
                'Pages per Sheet (N-Up)',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: PagesPerSheet.values.map((nUp) {
                  return ChoiceChip(
                    label: Text(nUp.label),
                    selected: _setup.pagesPerSheet == nUp,
                    onSelected: (_) => setState(
                      () => _setup = _setup.copyWith(pagesPerSheet: nUp),
                    ),
                  );
                }).toList(),
              ),
              if (_setup.pagesPerSheet != PagesPerSheet.one)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Cut Guide Borders'),
                  subtitle: const Text('Draw thin gray frames around each cell'),
                  value: _setup.showCutGuides,
                  onChanged: (v) =>
                      setState(() => _setup = _setup.copyWith(showCutGuides: v)),
                ),
              const SizedBox(height: 12),
              Text(
                'Margin: ${_setup.marginMm.round()} mm',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Slider(
                value: _setup.marginMm,
                min: 0,
                max: 25,
                divisions: 25,
                onChanged: (v) =>
                    setState(() => _setup = _setup.copyWith(marginMm: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Page Numbering'),
                subtitle: const Text('Print "Page X of Y" in the footer'),
                value: _setup.showPageNumbers,
                onChanged: (v) =>
                    setState(() => _setup = _setup.copyWith(showPageNumbers: v)),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop<PageSetup>(_setup),
                  child: const Text('Save Page Setup'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

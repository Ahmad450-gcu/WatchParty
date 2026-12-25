import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'icons.dart';
import 'kit.dart';
import 'theme.dart';

/// The licences of everything the app is built with, one row per package.
class LicencesScreen extends StatefulWidget {
  const LicencesScreen({super.key});

  @override
  State<LicencesScreen> createState() => _LicencesScreenState();
}

class _LicencesScreenState extends State<LicencesScreen> {
  late final Future<Map<String, List<LicenseEntry>>> _all = _collect();
  String? _open;

  Future<Map<String, List<LicenseEntry>>> _collect() async {
    final found = <String, List<LicenseEntry>>{};
    await for (final entry in LicenseRegistry.licenses) {
      for (final package in entry.packages) {
        (found[package] ??= []).add(entry);
      }
    }
    final names = found.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return {for (final name in names) name: found[name]!};
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Palette.velvet,
        body: SafeArea(
          child: Column(
            children: [
              WindowBar(
                leading: [
                  IconButton(
                    tooltip: 'Back',
                    icon: const Icon(Ic.back),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 6),
                ],
                title: const Text('Open-source licences', style: Type.heading),
              ),
              Expanded(
                child: FutureBuilder(
                  future: _all,
                  builder: (context, all) {
                    final data = all.data;
                    if (data == null) return const Center(child: Spinner());
                    final names = data.keys.toList();
                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 680),
                        child: ListView.builder(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 40),
                          itemCount: names.length,
                          itemBuilder: (_, i) => _row(names[i], data[names[i]]!),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );

  Widget _row(String name, List<LicenseEntry> entries) {
    final open = _open == name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Pressable(
          onTap: () => setState(() => _open = open ? null : name),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: [
              Expanded(child: Text(name, style: Type.label)),
              AnimatedRotation(
                turns: open ? 0.25 : 0,
                duration: Motion.quick,
                child: const Icon(Ic.chevronRight, size: 14, color: Palette.muted),
              ),
            ],
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 20),
            child: SelectionArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in entries)
                    for (final paragraph in entry.paragraphs)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(paragraph.text, style: Type.small),
                      ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

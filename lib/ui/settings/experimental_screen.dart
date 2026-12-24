import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout_store.dart';
import '../../core/tv_store.dart';
import '../../net/webos_client.dart';
import '../../theme/theme_manager.dart';
import '../widgets/app_switch.dart';
import '../widgets/ios_back_button.dart';
import '../widgets/section.dart';
import 'settings_rows.dart';
import 'tv_layout_screen.dart';

/// Settings > Experimental features: the switch for Remote layouts and, while on,
/// each TV's choice.
class ExperimentalScreen extends StatefulWidget {
  const ExperimentalScreen({super.key, required this.client});

  final WebOsClient client;

  @override
  State<ExperimentalScreen> createState() => _ExperimentalScreenState();
}

class _ExperimentalScreenState extends State<ExperimentalScreen> {
  Future<void> _openLayouts(String tvId) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TvLayoutScreen(client: widget.client, tvId: tvId, backLabel: 'Back'),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final prefs = widget.client.prefs;
    final on = LayoutStore.featureOn(prefs);
    final tvs = TvStore.list(prefs);
    final note = LayoutStore.switchedOffNote(prefs);
    void toggle() => setState(() => LayoutStore.setFeatureOn(prefs, !on));

    return Scaffold(
      backgroundColor: theme.windowBg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, IosBackButton.visible(context) ? 4 : 20, 16, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Align(alignment: Alignment.centerLeft, child: IosBackButton('Settings')),
              Padding(
                padding: const EdgeInsets.only(left: 6, right: 6, bottom: 14),
                child: Text(
                  'Experimental features',
                  style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold, color: theme.primaryText),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 6, right: 6, bottom: 20),
                child: Text(
                  'Big or unusual changes that are still being tried out. They can change or go away.',
                  style: TextStyle(fontSize: 17, height: 1.35, color: theme.secondaryText),
                ),
              ),
              SurfaceCard(
                child: Column(
                  children: [
                    MergeSemantics(
                      child: Semantics(
                        toggled: on,
                        child: InkWell(
                          onTap: toggle,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 60),
                            padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Remote layouts',
                                        style: TextStyle(fontSize: 17, color: theme.primaryText),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        'Six other remotes, set for each TV',
                                        style: TextStyle(fontSize: 15, color: theme.secondaryText),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Transform.scale(scale: 1.2, child: AppSwitch(value: on)),
                                const SizedBox(width: 4),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (on)
                      for (final tv in tvs) ...[
                        Padding(
                          padding: const EdgeInsets.only(left: 32),
                          child: Container(height: 1, color: theme.divider),
                        ),
                        SubRow(
                          label: tvs.length == 1 ? 'Layout for ${tv.name}' : tv.name,
                          value: LayoutStore.chosen(prefs, tv.id).label,
                          fontSize: 17,
                          height: 60,
                          onTap: () => unawaited(_openLayouts(tv.id)),
                        ),
                      ],
                  ],
                ),
              ),
              if (note != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 18, 6, 0),
                  child: Text(
                    note,
                    style: TextStyle(fontSize: 17, height: 1.35, color: theme.secondaryText),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

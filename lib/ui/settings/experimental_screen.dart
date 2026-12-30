import 'package:flutter/material.dart';

import '../../core/button_store.dart';
import '../../net/webos_client.dart';
import '../../theme/theme_manager.dart';
import '../widgets/app_switch.dart';
import '../widgets/ios_back_button.dart';
import '../widgets/section.dart';

/// Settings > Experimental features.
class ExperimentalScreen extends StatefulWidget {
  const ExperimentalScreen({super.key, required this.client});

  /// Off until there is an editor, so no build shows a switch that does nothing.
  static const editButtonsReady = false;

  /// Without a single feature on the page, Settings leaves its row out.
  static const hasFeatures = editButtonsReady;

  final WebOsClient client;

  @override
  State<ExperimentalScreen> createState() => _ExperimentalScreenState();
}

class _ExperimentalScreenState extends State<ExperimentalScreen> {
  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final prefs = widget.client.prefs;
    final on = ButtonStore.editingOn(prefs);
    void toggle() => setState(() => ButtonStore.setEditingOn(prefs, !on));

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
              if (ExperimentalScreen.editButtonsReady)
                SurfaceCard(
                  child: MergeSemantics(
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
                                      'Edit buttons',
                                      style: TextStyle(fontSize: 17, color: theme.primaryText),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      'Change what is on the full remote',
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
                ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../core/layout_store.dart';
import '../../core/tv_store.dart';
import '../../net/webos_client.dart';
import '../../theme/theme_manager.dart';
import '../main/main_screen.dart';
import '../main/remote_controller.dart';
import '../main/widgets/remote_corner.dart';
import '../widgets/app_icon.dart';
import 'layout_host.dart';
import 'remote_layout_view.dart';

// The room under the status bar on the 412 x 915 phone the sizes are drawn for
const _phone = Size(412, 842);

/// A picture of one TV's remote made of the remote's own widgets, laid out at
/// phone size and scaled down, so it cannot drift from the app.
class RemotePicture extends StatefulWidget {
  const RemotePicture({
    super.key,
    required this.client,
    required this.tvId,
    required this.layout,
    this.leftHanded = false,
  });

  final WebOsClient client;
  final String tvId;
  final RemoteLayout layout;
  final bool leftHanded;

  @override
  State<RemotePicture> createState() => _RemotePictureState();
}

class _RemotePictureState extends State<RemotePicture> {
  // Never resumed, so it talks to no TV
  late final RemoteController _controller;

  @override
  void initState() {
    super.initState();
    final prefs = widget.client.prefs;
    _controller = RemoteController(client: widget.client, prefs: prefs)
      ..status = TvStatus.connected
      ..currentVolume = 18
      ..tvName = TvStore.list(prefs).where((t) => t.id == widget.tvId).firstOrNull?.name ?? ''
      ..shortcuts = widget.client.loadShortcuts(widget.tvId);
    _controller.pictureNow = (title: _controller.shortcuts.firstOrNull?.title ?? 'YouTube', detail: 'Playing');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _remote(BuildContext context) {
    if (widget.layout == RemoteLayout.full) {
      return MainScreen.picture(client: widget.client, tvId: widget.tvId);
    }
    final theme = AppTheme.of(context);
    return Stack(
      children: [
        Positioned.fill(
          child: RemoteLayoutView(
            layout: widget.layout,
            host: LayoutHost.picture(_controller, leftHanded: widget.leftHanded),
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
                    child: Text(
                      _controller.tvName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: theme.primaryText),
                    ),
                  ),
                ),
                AppIcon('ic_chevron_down', size: 18, color: theme.secondaryText),
              ],
            ),
          ),
        ),
        Positioned(top: 12, right: 8, child: RemoteCorner(status: _controller.status, onSettings: () {})),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return ExcludeSemantics(
      child: ExcludeFocus(
        child: IgnorePointer(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: ColoredBox(
              color: theme.windowBg,
              child: SizedBox.expand(
                child: FittedBox(
                  alignment: Alignment.topCenter,
                  child: SizedBox.fromSize(
                    size: _phone,
                    child: MediaQuery(
                      data: MediaQuery.of(context).copyWith(
                        size: _phone,
                        padding: EdgeInsets.zero,
                        viewPadding: EdgeInsets.zero,
                        viewInsets: EdgeInsets.zero,
                        textScaler: TextScaler.noScaling,
                      ),
                      child: Material(color: theme.windowBg, child: Builder(builder: _remote)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

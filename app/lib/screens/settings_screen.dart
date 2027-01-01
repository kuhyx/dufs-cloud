import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:dufs_client/services/auto_move.dart';
import 'package:dufs_client/services/auto_move_runner.dart';
import 'package:dufs_client/services/auto_move_task.dart';
import 'package:dufs_client/services/backup_service.dart';
import 'package:dufs_client/services/settings.dart';
import 'package:dufs_client/site/site_app.dart';
import 'package:kuhy_credit/kuhy_credit.dart';
import 'package:material_ui/material_ui.dart';

/// The server a fresh install offers; the public build holds no address.
const String _kDefaultUrl = siteApp ? '' : 'https://kuhy-cloud.duckdns.org';

/// Screen to enter and save the dufs URL, username and password.
class SettingsScreen extends StatefulWidget {
  /// Creates the settings screen backed by [settings].
  const SettingsScreen({
    required this.settings,
    this.runAutoMove = runAutoMoveOnce,
    super.key,
  });

  /// The settings store to edit.
  final Settings settings;

  /// Runs one auto-move sweep now (injectable for tests).
  final Future<AutoMoveReport?> Function({bool force}) runAutoMove;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _url;
  late final TextEditingController _user;
  final TextEditingController _pass = TextEditingController();
  bool _saving = false;
  late bool _cue = widget.settings.completionSound;
  late final AutoMovePrefs _move = AutoMovePrefs(widget.settings.prefs);
  late bool _autoMove = _move.enabled;
  late final TextEditingController _folders = TextEditingController(
    text: _move.folders.join(', '),
  );
  bool _sweeping = false;

  @override
  void initState() {
    super.initState();
    _url = TextEditingController(
      text: widget.settings.baseUrl.isEmpty
          ? _kDefaultUrl
          : widget.settings.baseUrl,
    );
    _user = TextEditingController(text: widget.settings.username);
    // The WorkManager isolate writes the last sweep's report: read it fresh.
    unawaited(
      widget.settings.prefs.reload().then((_) {
        if (mounted) setState(() {});
      }),
    );
    unawaited(
      widget.settings.password().then((p) {
        if (mounted) _pass.text = p;
      }),
    );
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    _folders.dispose();
    super.dispose();
  }

  /// Auto-move needs all-files access; asks for it when it is missing.
  Future<void> _ensureAccess() async {
    final backup = BackupService.instance;
    if (!await backup.hasStoragePermission()) {
      await backup.requestStoragePermission();
    }
  }

  Future<void> _setAutoMove(bool enabled) async {
    setState(() => _autoMove = enabled);
    await _move.setEnabled(enabled: enabled);
    if (enabled) await _ensureAccess();
    await scheduleAutoMove(enabled: enabled);
  }

  Future<void> _sweepNow() async {
    setState(() => _sweeping = true);
    try {
      await _move.setFoldersText(_folders.text);
      await _ensureAccess();
      await widget.runAutoMove(force: true);
    } finally {
      if (mounted) setState(() => _sweeping = false);
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    await widget.settings.save(
      baseUrl: _url.text,
      username: _user.text,
      password: _pass.text,
    );
    if (mounted) Navigator.of(context).pop(true);
    // Ask for storage permission so the backup file can be written. Done
    // after popping so saving never waits on the permission prompt.
    if (!await BackupService.instance.hasStoragePermission()) {
      unawaited(BackupService.instance.requestStoragePermission());
    }
  }

  @override
  Widget build(BuildContext context) {
    // The gear that opened this screen shows what it is; the name is spoken.
    return AppPage(
      name: 'Settings',
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16).add(AppPage.room),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The browser build has no server, login or phone to sweep.
            if (!siteApp) ...[
              _field(Icons.link, 'Server', _url, url: true),
              const SizedBox(height: 12),
              _field(Icons.person, 'Username', _user),
              const SizedBox(height: 12),
              _field(Icons.lock, 'Password', _pass, obscure: true),
            ],
            if (!siteApp) ...[
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Align(
                  alignment: Alignment.centerLeft,
                  child: Icon(
                    Icons.volume_up,
                    semanticLabel: 'Completion sound',
                  ),
                ),
                value: _cue,
                onChanged: (v) {
                  setState(() => _cue = v!);
                  unawaited(widget.settings.setCompletionSound(enabled: v!));
                },
              ),
              CheckboxListTile(
                key: const Key('auto_move'),
                contentPadding: EdgeInsets.zero,
                title: const Align(
                  alignment: Alignment.centerLeft,
                  child: Icon(
                    Icons.drive_folder_upload,
                    semanticLabel: 'Move phone media to the cloud',
                  ),
                ),
                // No subtitle at all before the first sweep: an empty one
                // squeezes the tile below 44 px.
                subtitle: _move.last == null
                    ? null
                    : AutoMoveStatus(report: _move.last),
                value: _autoMove,
                onChanged: (v) => unawaited(_setAutoMove(v!)),
              ),
              if (_autoMove)
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        label: 'Phone folders',
                        child: TextField(
                          key: const Key('auto_move_folders'),
                          controller: _folders,
                          onChanged: (t) => unawaited(_move.setFoldersText(t)),
                          decoration: const InputDecoration(
                            prefixIcon: Icon(
                              Icons.folder,
                              semanticLabel: 'Phone folders',
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('auto_move_now'),
                      onPressed: _sweeping ? null : _sweepNow,
                      icon: _sweeping
                          ? const AppProgress.small()
                          : const Icon(Icons.sync, semanticLabel: 'Move now'),
                    ),
                  ],
                ),
              const SizedBox(height: 24),
              FilledButton(
                key: const Key('save'),
                onPressed: _saving ? null : _save,
                child: const Icon(Icons.check, semanticLabel: 'Save'),
              ),
            ],
            const SizedBox(height: 24),
            const Center(child: KuhyCredit()),
          ],
        ),
      ),
    );
  }

  /// A field named by its prefix glyph; [spoken] is the screen-reader label.
  Widget _field(
    IconData icon,
    String spoken,
    TextEditingController controller, {
    bool url = false,
    bool obscure = false,
  }) => Semantics(
    label: spoken,
    child: TextField(
      controller: controller,
      keyboardType: url ? TextInputType.url : null,
      obscureText: obscure,
      decoration: InputDecoration(
        prefixIcon: Icon(icon, semanticLabel: spoken),
      ),
    ),
  );
}

/// The last auto-move sweep in glyphs and numbers: files that left the
/// phone, files that failed, files waiting, and when it ran. A sweep that
/// could not run shows a warning glyph carrying the reason for screen
/// readers.
class AutoMoveStatus extends StatelessWidget {
  /// Shows [report]; nothing when no sweep has run.
  const AutoMoveStatus({required this.report, super.key});

  /// The last sweep, or null.
  final AutoMoveReport? report;

  @override
  Widget build(BuildContext context) {
    final r = report;
    if (r == null) return const SizedBox.shrink();
    final error = Theme.of(context).colorScheme.error;
    Widget count(IconData icon, String spoken, int n, {Color? color}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color, semanticLabel: spoken),
        const SizedBox(width: 4),
        Text('$n'),
        const SizedBox(width: 12),
      ],
    );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (r.error != null)
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Icon(
              Icons.warning_amber,
              size: 16,
              color: error,
              semanticLabel: r.error,
            ),
          )
        else ...[
          count(Icons.cloud_done, 'Moved', r.cleared),
          if (r.failed > 0)
            count(Icons.error_outline, 'Failed', r.failed, color: error),
          if (r.waiting > 0) count(Icons.hourglass_empty, 'Waiting', r.waiting),
        ],
        const Icon(Icons.schedule, size: 16, semanticLabel: 'Last run'),
        const SizedBox(width: 4),
        Text(_when(r.finishedAt)),
      ],
    );
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String _when(DateTime t) {
    final now = DateTime.now();
    final time = '${_two(t.hour)}:${_two(t.minute)}';
    final today =
        t.year == now.year && t.month == now.month && t.day == now.day;
    return today ? time : '${_two(t.day)}.${_two(t.month)} $time';
  }
}

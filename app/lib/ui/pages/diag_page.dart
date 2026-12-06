/// Network, LAN and relay snapshot. Opened from Settings.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_identity.dart';
import '../../core/sync_engine.dart';
import '../../diag/diag_probe.dart';
import '../../diag/diagnose.dart';
import '../../l10n/app_localizations.dart';
import '../../protocol/constants.dart';
import '../providers.dart';

/// [probe] replaces the live check. Tests pass a stub so the page does not
/// open a socket.
class DiagPage extends ConsumerStatefulWidget {
  const DiagPage({super.key, this.probe});

  final Future<List<DiagLine>> Function(SyncEngine engine)? probe;

  @override
  ConsumerState<DiagPage> createState() => _DiagPageState();
}

class _DiagPageState extends ConsumerState<DiagPage> {
  var _busy = true;
  List<DiagLine> _lines = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _run();
    });
  }

  Future<void> _run() async {
    setState(() => _busy = true);
    final engine = ref.read(engineProvider);
    List<DiagLine> lines;
    try {
      lines = await (widget.probe ?? runDiag)(engine);
    } on Object catch (e) {
      lines = [DiagLine(DiagCode.lastError, DiagLevel.warn, extra: '$e')];
    }
    if (!mounted) return;
    setState(() {
      _lines = lines;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l.diagTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(
            l.aboutBody(kAppName, kAppVersion, kProtoVersion),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              key: const Key('diag-run'),
              onPressed: _busy ? null : _run,
              icon: const Icon(Icons.refresh),
              label: Text(l.diagRun),
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
          const SizedBox(height: 8),
          for (final line in _lines) _DiagRow(line: line),
        ],
      ),
    );
  }
}

class _DiagRow extends StatelessWidget {
  const _DiagRow({required this.line});

  final DiagLine line;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final color = switch (line.level) {
      DiagLevel.ok => theme.colorScheme.primary,
      DiagLevel.warn => theme.colorScheme.tertiary,
      DiagLevel.bad => theme.colorScheme.error,
    };
    final icon = switch (line.level) {
      DiagLevel.ok => Icons.check_circle_outline,
      DiagLevel.warn => Icons.warning_amber_outlined,
      DiagLevel.bad => Icons.error_outline,
    };
    final detail = line.code == DiagCode.lastError ? null : line.extra;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_lineText(l, line)),
                if (detail != null && detail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      detail,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _lineText(AppLocalizations l, DiagLine line) {
  return switch (line.code) {
    DiagCode.netOffline => l.diagNetOffline,
    DiagCode.netVpn => l.diagNetVpn,
    DiagCode.netUp => l.diagNetUp,
    DiagCode.lanOffline => l.diagLanOffline,
    DiagCode.lanVpn => l.diagLanVpn,
    DiagCode.lanQuiet => l.diagLanQuiet,
    DiagCode.lanPeers => l.diagLanPeers(line.n ?? 0),
    DiagCode.lanDown => l.diagLanDown,
    DiagCode.relayNone => l.diagRelayNone,
    DiagCode.relayOk => l.diagRelayOk(line.n ?? 0),
    DiagCode.relayOffline => l.diagRelayOffline,
    DiagCode.relayDns => l.diagRelayDns,
    DiagCode.relayDown => l.diagRelayDown,
    DiagCode.relayUnauthorized => l.diagRelayUnauthorized,
    DiagCode.relayRevoked => l.diagRelayRevoked,
    DiagCode.relayLimited => l.diagRelayLimited,
    DiagCode.lastError => l.diagLastError(line.extra ?? ''),
  };
}

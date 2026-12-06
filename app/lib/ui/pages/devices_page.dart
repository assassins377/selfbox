import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

import '../../core/sync_engine.dart';
import '../../l10n/app_localizations.dart';
import '../../relay/relay_client.dart';
import '../format.dart';
import '../providers.dart';
import 'scan_page.dart';

bool get _hasCamera => Platform.isAndroid || Platform.isIOS;

String _defaultAlias() {
  if (Platform.isAndroid) return 'Android';
  try {
    return Platform.localHostname;
  } on Object {
    return Platform.operatingSystem;
  }
}

String errorText(AppLocalizations l, Object e) => switch (e) {
  PairingException(:final failure) => switch (failure) {
    PairFailure.badCode => l.pairErrBadCode,
    PairFailure.notFound => l.pairErrNotFound,
    PairFailure.alreadyAnswered => l.pairErrAnswered,
    PairFailure.otherRelay => l.pairErrOtherRelay,
    PairFailure.expired => l.pairExpired,
    PairFailure.corrupt => l.pairErrCorrupt,
    PairFailure.cancelled => '',
  },
  RelayException(status: 403) ||
  RelayException(code: 'forbidden') => l.errForbidden,
  RelayException(status: 410) => l.errInviteUsed,
  RelayException(:final status, :final code) => '${l.errRelay} ($status $code)',
  SocketException() || HttpException() => '${l.errNetwork}: $e',
  FormatException(:final message) => message,
  _ => '$e',
};

/// Devices & pairing.
class DevicesPage extends ConsumerWidget {
  const DevicesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final account = ref.watch(accountProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l.navDevices)),
      body: account == null ? const OnboardingView() : const _PairedView(),
    );
  }
}

/// No space yet: create one (first device) or join with a link / QR.
class OnboardingView extends ConsumerStatefulWidget {
  const OnboardingView({super.key});

  @override
  ConsumerState<OnboardingView> createState() => _OnboardingViewState();
}

class _OnboardingViewState extends ConsumerState<OnboardingView> {
  final _relay = TextEditingController();
  final _boot = TextEditingController();
  final _alias = TextEditingController(text: _defaultAlias());
  final _link = TextEditingController();
  final _proxy = TextEditingController();
  _OnbMode _mode = _hasCamera ? _OnbMode.link : _OnbMode.qr;
  bool _busy = false;
  String? _error;
  PairingSession? _pairing;

  @override
  void dispose() {
    _pairing?.cancel();
    for (final c in [_relay, _boot, _alias, _link, _proxy]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
      final e = ref.read(engineProvider);
      e.start();
      ref.read(accountTickProvider.notifier).bump();
    } on Object catch (e) {
      if (mounted) {
        setState(() => _error = errorText(AppLocalizations.of(context), e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Reverse pairing: show a QR here, the existing device scans it.
  Future<void> _startPairing() async {
    final engine = ref.read(engineProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    PairingSession? session;
    try {
      session = await engine.startPairing(
        relayUrl: _relay.text,
        alias: _alias.text.trim(),
        proxy: _proxy.text,
      );
      if (!mounted) {
        session.cancel();
        return;
      }
      setState(() => _pairing = session);
      await engine.awaitPairing(session);
      engine.start();
      ref.read(accountTickProvider.notifier).bump();
    } on PairingException catch (e) {
      if (e.failure != PairFailure.cancelled && mounted) {
        setState(() => _error = errorText(AppLocalizations.of(context), e));
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() => _error = errorText(AppLocalizations.of(context), e));
      }
    } finally {
      session?.cancel();
      if (mounted) {
        setState(() {
          _pairing = null;
          _busy = false;
        });
      }
    }
  }

  Future<void> _scan() async {
    final v = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const ScanPage()));
    if (v != null) setState(() => _link.text = v);
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    if (d?.text != null) setState(() => _link.text = d!.text!.trim());
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final engine = ref.read(engineProvider);
    final theme = Theme.of(context);
    final alias = TextField(
      key: const Key('alias'),
      controller: _alias,
      decoration: InputDecoration(labelText: l.deviceName),
    );
    final proxy = ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(l.proxyOptional),
      children: [
        TextField(
          key: const Key('proxy'),
          controller: _proxy,
          decoration: InputDecoration(
            labelText: l.proxy,
            hintText: 'socks5://127.0.0.1:10808',
            helperText: l.proxyHelp,
            helperMaxLines: 3,
          ),
        ),
      ],
    );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(l.onboardingTitle, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(l.onboardingBody, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 16),
            SegmentedButton<_OnbMode>(
              key: const Key('onboarding-mode'),
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: _OnbMode.qr,
                  label: Text(l.joinByQr, textAlign: TextAlign.center),
                ),
                ButtonSegment(
                  value: _OnbMode.link,
                  label: Text(l.modeLink, textAlign: TextAlign.center),
                ),
                ButtonSegment(
                  value: _OnbMode.create,
                  label: Text(l.createSpace, textAlign: TextAlign.center),
                ),
              ],
              selected: {_mode},
              onSelectionChanged: _pairing != null
                  ? null
                  : (s) => setState(() => _mode = s.first),
            ),
            const SizedBox(height: 16),
            if (_mode == _OnbMode.qr) ...[
              if (_pairing != null)
                PairQrPanel(
                  session: _pairing!,
                  onCancel: () => _pairing?.cancel(),
                )
              else ...[
                Text(l.pairQrHelp),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('pair-relay'),
                  controller: _relay,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: l.relayUrl,
                    hintText: 'https://relay.example.org:8480/…',
                    suffixIcon: IconButton(
                      tooltip: l.paste,
                      icon: const Icon(Icons.content_paste),
                      onPressed: () async {
                        final d = await Clipboard.getData(Clipboard.kTextPlain);
                        if (d?.text != null) {
                          setState(() => _relay.text = d!.text!.trim());
                        }
                      },
                    ),
                  ),
                ),
                alias,
                proxy,
                const SizedBox(height: 8),
                FilledButton.icon(
                  key: const Key('pair-start'),
                  onPressed: _busy ? null : _startPairing,
                  icon: const Icon(Icons.qr_code_2),
                  label: Text(l.pairQrShow),
                ),
              ],
            ] else if (_mode == _OnbMode.link) ...[
              Text(l.joinHelp),
              const SizedBox(height: 12),
              if (_hasCamera)
                FilledButton.icon(
                  onPressed: _busy ? null : _scan,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(l.scanQr),
                ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('link'),
                controller: _link,
                minLines: 1,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: l.pairingLink,
                  hintText: 'lsbox://join?…',
                  suffixIcon: IconButton(
                    tooltip: l.paste,
                    icon: const Icon(Icons.content_paste),
                    onPressed: _paste,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              alias,
              proxy,
              const SizedBox(height: 8),
              FilledButton(
                key: const Key('join'),
                onPressed: _busy
                    ? null
                    : () => _run(
                        () => engine.join(
                          link: _link.text,
                          alias: _alias.text.trim(),
                          proxy: _proxy.text,
                        ),
                      ),
                child: Text(l.joinAction),
              ),
            ] else ...[
              Text(l.createHelp),
              const SizedBox(height: 12),
              TextField(
                key: const Key('relay-url'),
                controller: _relay,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: l.relayUrl,
                  hintText: 'https://relay.example.org',
                ),
              ),
              TextField(
                key: const Key('bootstrap'),
                controller: _boot,
                obscureText: true,
                decoration: InputDecoration(labelText: l.bootstrapToken),
              ),
              alias,
              proxy,
              const SizedBox(height: 8),
              FilledButton(
                key: const Key('create'),
                onPressed: _busy
                    ? null
                    : () => _run(
                        () => engine.createSpace(
                          relayUrl: _relay.text,
                          bootstrapToken: _boot.text,
                          alias: _alias.text.trim(),
                          proxy: _proxy.text,
                        ),
                      ),
                child: Text(l.createAction),
              ),
            ],
            if (_busy && _pairing == null)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  key: const Key('onboarding-error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

enum _OnbMode { qr, link, create }

/// QR + typed code + confirmation digits while waiting for the other device.
class PairQrPanel extends StatefulWidget {
  const PairQrPanel({super.key, required this.session, required this.onCancel});
  final PairingSession session;
  final VoidCallback onCancel;

  @override
  State<PairQrPanel> createState() => _PairQrPanelState();
}

class _PairQrPanelState extends State<PairQrPanel> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(
      const Duration(seconds: 1),
      (_) => mounted ? setState(() {}) : null,
    );
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = widget.session;
    final left = s.expiresAt.difference(DateTime.now());
    final secs = left.isNegative ? 0 : left.inSeconds;
    final mono = theme.textTheme.titleLarge?.copyWith(
      fontFamily: 'monospace',
      letterSpacing: 2,
      fontWeight: FontWeight.w600,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            color: Colors.white,
            padding: const EdgeInsets.all(12),
            child: SizedBox(
              width: 240,
              height: 240,
              child: PrettyQrView.data(
                key: const Key('pair-qr'),
                data: s.uri,
                errorCorrectLevel: QrErrorCorrectLevel.M,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(l.pairVerify, style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        Text(
          s.verification,
          key: const Key('pair-verification'),
          style: theme.textTheme.displaySmall?.copyWith(
            fontFamily: 'monospace',
            fontWeight: FontWeight.bold,
            letterSpacing: 4,
          ),
        ),
        Text(l.pairVerifyHelp, style: theme.textTheme.bodySmall),
        const SizedBox(height: 16),
        Text(l.pairManualCode, style: theme.textTheme.labelLarge),
        Row(
          children: [
            Flexible(
              child: SelectableText(
                s.code.display,
                key: const Key('pair-code-text'),
                style: mono,
              ),
            ),
            IconButton(
              tooltip: l.copy,
              icon: const Icon(Icons.copy),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: s.code.display));
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(l.copied)));
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        const LinearProgressIndicator(),
        const SizedBox(height: 8),
        Text(l.pairWaiting),
        Text(
          l.pairExpiresIn(
            '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}',
          ),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const Key('pair-cancel'),
          onPressed: widget.onCancel,
          child: Text(l.cancel),
        ),
      ],
    );
  }
}

class _PairedView extends ConsumerStatefulWidget {
  const _PairedView();

  @override
  ConsumerState<_PairedView> createState() => _PairedViewState();
}

class _PairedViewState extends ConsumerState<_PairedView> {
  Future<List<DeviceInfo>>? _devices;

  @override
  void initState() {
    super.initState();
    _devices = ref.read(engineProvider).devices();
  }

  void _reload() {
    final f = ref.read(engineProvider).devices();
    setState(() {
      _devices = f;
    });
  }

  Future<void> _addDevice() async {
    final l = AppLocalizations.of(context);
    final choice = await showModalBottomSheet<_AddChoice>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_hasCamera)
              ListTile(
                key: const Key('add-scan'),
                leading: const Icon(Icons.qr_code_scanner),
                title: Text(l.addDeviceScan),
                onTap: () => Navigator.pop(ctx, _AddChoice.scan),
              ),
            ListTile(
              key: const Key('add-code'),
              leading: const Icon(Icons.keyboard_outlined),
              title: Text(l.addDeviceCode),
              onTap: () => Navigator.pop(ctx, _AddChoice.code),
            ),
            ListTile(
              key: const Key('add-invite'),
              leading: const Icon(Icons.qr_code_2),
              title: Text(l.addDeviceInvite),
              onTap: () => Navigator.pop(ctx, _AddChoice.invite),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case _AddChoice.scan:
        final v = await Navigator.of(context)
            .push<String>(MaterialPageRoute(builder: (_) => const ScanPage()));
        if (v != null) await _pairFlow(v);
      case _AddChoice.code:
        final v = await showDialog<String>(
          context: context,
          builder: (_) => const _CodeEntryDialog(),
        );
        if (v != null) await _pairFlow(v);
      case _AddChoice.invite:
        await _invite();
    }
  }

  /// Reverse pairing, existing-device side: look up, confirm the matching
  /// code with the user, then deliver the space key to the new device.
  Future<void> _pairFlow(String input) async {
    final l = AppLocalizations.of(context);
    final engine = ref.read(engineProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final info = await engine.pairLookup(input);
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => PairConfirmDialog(info: info),
      );
      if (ok != true) return;
      await engine.pairApprove(info);
      messenger.showSnackBar(SnackBar(content: Text(l.pairDone(info.alias))));
      if (mounted) _reload();
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(errorText(l, e))));
    }
  }

  Future<void> _invite() async {
    final l = AppLocalizations.of(context);
    try {
      final link = await ref.read(engineProvider).invite();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => InviteDialog(link: link),
      );
      _reload();
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorText(l, e))));
      }
    }
  }

  Future<void> _relaySettings() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => const RelaySettingsDialog(),
    );
    if (changed == true) {
      ref.read(accountTickProvider.notifier).bump();
      _reload();
    }
  }

  Future<void> _recovery() async {
    final l = AppLocalizations.of(context);
    final key = ref.read(engineProvider).recoveryKey();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.recoveryKey),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.recoveryWarning),
            const SizedBox(height: 12),
            SelectableText(
              key,
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: key)),
            child: Text(l.copy),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l.close),
          ),
        ],
      ),
    );
  }

  Future<void> _leave() async {
    final l = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.leaveSpace),
        content: Text(l.leaveWarning),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l.leaveSpace),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(engineProvider).leave();
    ref.read(accountTickProvider.notifier).bump();
  }

  Future<void> _revoke(DeviceInfo d) async {
    final l = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.revokeDevice),
        content: Text(l.revokeWarning(d.alias ?? shortId(d.deviceId))),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l.revokeDevice),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(engineProvider).revoke(d.deviceId);
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorText(l, e))));
      }
    }
    _reload();
  }

  IconData _typeIcon(String? t) => switch (t) {
    'android' || 'ios' => Icons.smartphone,
    'cli' => Icons.terminal,
    _ => Icons.computer,
  };

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final a = ref.watch(accountProvider)!;
    final st = ref.watch(statusProvider).value;
    final online = st?.conn == RelayConn.online;
    return RefreshIndicator(
      onRefresh: () async => _reload(),
      child: ListView(
        children: [
          ListTile(
            leading: const CircleAvatar(child: Icon(Icons.person)),
            title: Text(a.alias),
            subtitle: Text('${l.thisDevice} · ${shortId(a.deviceId)}'),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: FilledButton.icon(
              key: const Key('add-device'),
              onPressed: _addDevice,
              icon: const Icon(Icons.qr_code_2),
              label: Text(l.pairDevice),
            ),
          ),
          ListTile(
            key: const Key('relay-settings'),
            leading: Icon(
              online ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
            ),
            title: Text(l.relayServer),
            subtitle: Text(
              '${a.relayUrl}${a.proxy == null ? '' : '\n${l.proxy}: ${a.proxy}'}',
            ),
            isThreeLine: a.proxy != null,
            trailing: const Icon(Icons.edit_outlined),
            onTap: _relaySettings,
          ),
          const Divider(),
          ListTile(
            title: Text(
              l.devicesInSpace,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            trailing: IconButton(
              tooltip: l.refresh,
              icon: const Icon(Icons.refresh),
              onPressed: _reload,
            ),
          ),
          FutureBuilder<List<DeviceInfo>>(
            future: _devices,
            builder: (context, snap) {
              if (snap.hasError) {
                return ListTile(
                  leading: const Icon(Icons.error_outline),
                  title: Text(errorText(l, snap.error!)),
                );
              }
              if (!snap.hasData) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final online =
                  ref.watch(lanOnlineProvider).asData?.value ??
                  const <String>{};
              return Column(
                children: [
                  for (final d in snap.data!)
                    ListTile(
                      leading: Icon(_typeIcon(d.type)),
                      title: Text(
                        d.alias ?? shortId(d.deviceId),
                        style: d.revoked
                            ? const TextStyle(
                                decoration: TextDecoration.lineThrough,
                              )
                            : null,
                      ),
                      subtitle: Text(
                        [
                          shortId(d.deviceId),
                          if (d.isSelf) l.thisDevice,
                          if (d.revoked) l.revoked,
                          if (!d.isSelf &&
                              !d.revoked &&
                              online.contains(d.deviceId))
                            l.lanHere,
                          if (!d.revoked && d.lastSeen > 0)
                            l.lastSeen(fmtTime(context, d.lastSeen * 1000)),
                        ].join(' · '),
                      ),
                      trailing: d.isSelf || d.revoked
                          ? null
                          : IconButton(
                              tooltip: l.revokeDevice,
                              icon: const Icon(Icons.block),
                              onPressed: () => _revoke(d),
                            ),
                    ),
                ],
              );
            },
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.key_outlined),
            title: Text(l.recoveryKey),
            subtitle: Text(l.recoveryHelp),
            onTap: _recovery,
          ),
          ListTile(
            leading: const Icon(Icons.logout),
            title: Text(l.leaveSpace),
            onTap: _leave,
          ),
        ],
      ),
    );
  }
}

enum _AddChoice { scan, code, invite }

class _CodeEntryDialog extends StatefulWidget {
  const _CodeEntryDialog();

  @override
  State<_CodeEntryDialog> createState() => _CodeEntryDialogState();
}

class _CodeEntryDialogState extends State<_CodeEntryDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    void submit() {
      if (_c.text.trim().isNotEmpty) Navigator.pop(context, _c.text.trim());
    }

    return AlertDialog(
      title: Text(l.addDeviceCode),
      content: TextField(
        key: const Key('pair-code-input'),
        controller: _c,
        autofocus: true,
        textCapitalization: TextCapitalization.characters,
        style: const TextStyle(fontFamily: 'monospace', letterSpacing: 2),
        decoration: const InputDecoration(hintText: 'ABCD-EFGH-JKMN-PQRS'),
        onSubmitted: (_) => submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          key: const Key('pair-code-go'),
          onPressed: submit,
          child: Text(l.pairLookup),
        ),
      ],
    );
  }
}

/// Existing device: name + confirmation code to compare with the new screen.
class PairConfirmDialog extends StatelessWidget {
  const PairConfirmDialog({super.key, required this.info});
  final PairRequestInfo info;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(l.pairConfirmTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                info.deviceType == 'android' || info.deviceType == 'ios'
                    ? Icons.smartphone
                    : Icons.computer,
              ),
              title: Text(
                info.alias.isEmpty ? shortId(info.deviceId) : info.alias,
                key: const Key('pair-confirm-name'),
              ),
              subtitle: Text(shortId(info.deviceId)),
            ),
            Text(
              l.pairConfirmBody(
                info.alias.isEmpty ? shortId(info.deviceId) : info.alias,
              ),
            ),
            const SizedBox(height: 16),
            Center(
              child: Text(
                info.verification,
                key: const Key('pair-confirm-code'),
                style: theme.textTheme.displaySmall?.copyWith(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.bold,
                  letterSpacing: 4,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(l.pairConfirmCodeHelp, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l.cancel),
        ),
        FilledButton(
          key: const Key('pair-confirm'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(l.pairConfirm),
        ),
      ],
    );
  }
}

class InviteDialog extends StatelessWidget {
  const InviteDialog({super.key, required this.link});
  final String link;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l.pairDevice),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: 260,
                  height: 260,
                  child: PrettyQrView.data(
                    key: const Key('invite-qr'),
                    data: link,
                    errorCorrectLevel: QrErrorCorrectLevel.M,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(l.inviteHelp, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: link));
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(l.copied)));
          },
          icon: const Icon(Icons.copy),
          label: Text(l.copyLink),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.close),
        ),
      ],
    );
  }
}

class RelaySettingsDialog extends ConsumerStatefulWidget {
  const RelaySettingsDialog({super.key});

  @override
  ConsumerState<RelaySettingsDialog> createState() =>
      _RelaySettingsDialogState();
}

class _RelaySettingsDialogState extends ConsumerState<RelaySettingsDialog> {
  late final _relay = TextEditingController(
    text: ref.read(engineProvider).account!.relayUrl,
  );
  late final _proxy = TextEditingController(
    text: ref.read(engineProvider).account!.proxy ?? '',
  );
  late final _alias = TextEditingController(
    text: ref.read(engineProvider).account!.alias,
  );
  String? _error;

  @override
  void dispose() {
    _relay.dispose();
    _proxy.dispose();
    _alias.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l.relayServer),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _relay,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(labelText: l.relayUrl),
            ),
            TextField(
              controller: _proxy,
              decoration: InputDecoration(
                labelText: l.proxy,
                hintText: 'socks5://127.0.0.1:10808',
                helperText: l.proxyHelp,
                helperMaxLines: 3,
              ),
            ),
            TextField(
              controller: _alias,
              decoration: InputDecoration(
                labelText: l.deviceName,
                helperText: l.aliasLocalOnly,
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: () async {
            try {
              await ref
                  .read(engineProvider)
                  .updateSettings(
                    relayUrl: _relay.text,
                    proxy: _proxy.text,
                    alias: _alias.text,
                  );
              if (context.mounted) Navigator.pop(context, true);
            } on Object catch (e) {
              setState(() => _error = errorText(l, e));
            }
          },
          child: Text(l.save),
        ),
      ],
    );
  }
}

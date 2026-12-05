import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/cloud_auth.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../shared/widgets.dart';
import 'server_address_dialog.dart';

/// Sign in with an email and password or an emailed link (real accounts), or with a development
/// test account when the server runs in development mode. The server refuses development tokens
/// anywhere else.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  static const _resendWait = 60;

  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;

  /// Signing in with an emailed link instead of a password.
  bool _useLink = false;

  /// Making a new account (password form).
  bool _create = false;
  bool _showPassword = false;
  String? _error;

  /// The address a link was sent to; the screen then shows "check your email".
  String? _sentTo;
  int _resendIn = 0;
  Timer? _countdown;

  /// The user chose the development test account instead of an emailed link.
  bool _useDev = false;

  @override
  void dispose() {
    _countdown?.cancel();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  String get _address => _email.text.trim();

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendLink(CloudAuthConfig config) async {
    if (_sentTo == null && !_form.currentState!.validate()) return;
    final email = _sentTo ?? _address;
    await _run(() async {
      await ref.read(sessionProvider.notifier).sendSignInLink(config, email);
      if (!mounted) return;
      setState(() => _sentTo = email);
      _startCountdown();
    });
  }

  void _startCountdown() {
    _countdown?.cancel();
    setState(() => _resendIn = _resendWait);
    _countdown = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _resendIn--);
      if (_resendIn <= 0) t.cancel();
    });
  }

  Future<void> _signInPassword(CloudAuthConfig config) async {
    if (!_form.currentState!.validate()) return;
    await _run(
      () => ref.read(sessionProvider.notifier).signInWithPassword(config, _address, _password.text, create: _create),
    );
  }

  Future<void> _signInDev() async {
    if (!_form.currentState!.validate()) return;
    await _run(() => ref.read(sessionProvider.notifier).signInDev(_address));
  }

  /// The API client and system info follow the address, so the screen reconnects by itself.
  Future<void> _changeServer() async {
    final server = ref.read(serverAddressProvider.notifier);
    final choice = await askServerAddress(context, current: ref.read(serverAddressProvider));
    if (choice == null) return;
    setState(() {
      _error = null;
      _sentTo = null;
    });
    await server.change(choice.address);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final info = ref.watch(systemInfoProvider);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(SfSpace.lg),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Container(
                        width: 56,
                        height: 56,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(gradient: sfAccentGradient, borderRadius: BorderRadius.circular(16)),
                        child: const Icon(Icons.auto_awesome_motion_rounded, color: SfColors.onAccent, size: 30),
                      ),
                    ),
                    const SizedBox(height: SfSpace.lg),
                    Text('Tell the story.\nWe\u2019ll help you edit it.', style: t.displaySmall),
                    const SizedBox(height: SfSpace.sm),
                    Text(
                      'Record yourself explaining something. StoryForge proposes cuts, captions and visuals; '
                      'you approve every change.',
                      style: t.bodyMedium,
                    ),
                    const SizedBox(height: SfSpace.xl),
                    ...switch (info) {
                      AsyncLoading() => [const LoadingView(label: 'Contacting server')],
                      AsyncError(:final error) => [
                        ErrorView(error: error, onRetry: () => ref.invalidate(systemInfoProvider)),
                      ],
                      AsyncData(:final value) => _body(context, value),
                    },
                    const SizedBox(height: SfSpace.lg),
                    _ServerRow(address: ref.watch(serverAddressProvider), onChange: _changeServer),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context, SystemInfo info) {
    final cloud = info.cloudAuth;
    final devAvailable = info.environment == 'development';
    if (cloud == null && !devAvailable) {
      return const [
        MessageView(
          icon: Icons.lock_outline_rounded,
          title: 'Sign-in is not set up on this server',
          message: 'Ask whoever runs this StoryForge server to turn on account sign-in, or connect to another server.',
        ),
      ];
    }
    if (cloud == null || _useDev) return _devForm(context, canGoBack: cloud != null);
    if (_sentTo != null) return _checkEmail(context, cloud);
    if (!_useLink) return _passwordForm(context, cloud, devAvailable: devAvailable);
    return _linkForm(context, cloud, devAvailable: devAvailable);
  }

  Widget _devButton() => TextButton(
    onPressed:
        () => setState(() {
          _useDev = true;
          _error = null;
        }),
    child: const Text('Use a development test account'),
  );

  List<Widget> _passwordForm(BuildContext context, CloudAuthConfig cloud, {required bool devAvailable}) {
    final t = Theme.of(context).textTheme;
    void submit() => _signInPassword(cloud);
    return [
      Text(_create ? 'Create your account' : 'Sign in', style: t.titleMedium),
      const SizedBox(height: SfSpace.xs),
      Text(
        _create
            ? 'Use your email and choose a password of at least 8 characters.'
            : 'Sign in with your email and password.',
        style: t.bodyMedium,
      ),
      const SizedBox(height: SfSpace.md),
      _emailField(submit),
      const SizedBox(height: SfSpace.sm),
      TextFormField(
        key: const Key('sign-in-password'),
        controller: _password,
        obscureText: !_showPassword,
        autofillHints: [_create ? AutofillHints.newPassword : AutofillHints.password],
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.go,
        onFieldSubmitted: (_) => submit(),
        decoration: InputDecoration(
          labelText: 'Password',
          suffixIcon: IconButton(
            tooltip: _showPassword ? 'Hide password' : 'Show password',
            icon: Icon(_showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined),
            onPressed: () => setState(() => _showPassword = !_showPassword),
          ),
        ),
        validator: (v) {
          final s = v ?? '';
          if (s.isEmpty) return 'Enter your password';
          if (_create && s.length < 8) return 'At least 8 characters';
          return null;
        },
      ),
      ..._errorText(context),
      const SizedBox(height: SfSpace.lg),
      PrimaryButton(
        key: const Key('sign-in-submit'),
        label: _create ? 'Create account' : 'Sign in',
        onPressed: submit,
        busy: _busy,
      ),
      const SizedBox(height: SfSpace.sm),
      TextButton(
        key: const Key('sign-in-toggle-create'),
        onPressed:
            () => setState(() {
              _create = !_create;
              _error = null;
            }),
        child: Text(_create ? 'I already have an account' : 'New here? Create an account'),
      ),
      TextButton(
        onPressed:
            () => setState(() {
              _useLink = true;
              _error = null;
            }),
        child: const Text('Email me a sign-in link instead'),
      ),
      if (devAvailable) _devButton(),
    ];
  }

  Widget _emailField(VoidCallback onSubmit) => TextFormField(
    key: const Key('sign-in-email'),
    controller: _email,
    keyboardType: TextInputType.emailAddress,
    autofillHints: const [AutofillHints.email],
    autocorrect: false,
    textInputAction: TextInputAction.go,
    onFieldSubmitted: (_) => onSubmit(),
    decoration: const InputDecoration(labelText: 'Email'),
    validator: (v) {
      final s = v?.trim() ?? '';
      return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(s) ? null : 'Enter a valid email';
    },
  );

  List<Widget> _errorText(BuildContext context) => [
    if (_error != null) ...[
      const SizedBox(height: SfSpace.sm),
      Text(_error!, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: SfColors.danger)),
    ],
  ];

  List<Widget> _linkForm(BuildContext context, CloudAuthConfig cloud, {required bool devAvailable}) {
    final t = Theme.of(context).textTheme;
    return [
      Text('Sign in', style: t.titleMedium),
      const SizedBox(height: SfSpace.xs),
      Text(
        'Enter your email and we\u2019ll send you a sign-in link. No password needed. '
        'A new email creates your account.',
        style: t.bodyMedium,
      ),
      const SizedBox(height: SfSpace.md),
      _emailField(() => _sendLink(cloud)),
      ..._errorText(context),
      const SizedBox(height: SfSpace.lg),
      PrimaryButton(label: 'Email me a sign-in link', onPressed: () => _sendLink(cloud), busy: _busy),
      const SizedBox(height: SfSpace.sm),
      TextButton(
        onPressed:
            () => setState(() {
              _useLink = false;
              _error = null;
            }),
        child: const Text('Use a password instead'),
      ),
      if (devAvailable) _devButton(),
    ];
  }

  List<Widget> _checkEmail(BuildContext context, CloudAuthConfig cloud) {
    final t = Theme.of(context).textTheme;
    return [
      Row(
        children: [
          const Icon(Icons.mark_email_unread_outlined, color: SfColors.accent),
          const SizedBox(width: SfSpace.sm),
          Expanded(child: Text('Check your email', style: t.titleMedium)),
        ],
      ),
      const SizedBox(height: SfSpace.sm),
      Text(
        'We sent a sign-in link to $_sentTo. Open it on this phone and StoryForge signs you in. '
        'It can take a minute to arrive; check your spam folder too.',
        key: const Key('sign-in-sent'),
        style: t.bodyMedium,
      ),
      ..._errorText(context),
      const SizedBox(height: SfSpace.lg),
      OutlinedButton(
        onPressed: _busy || _resendIn > 0 ? null : () => _sendLink(cloud),
        child: Text(_resendIn > 0 ? 'Send again in $_resendIn s' : 'Send the link again'),
      ),
      const SizedBox(height: SfSpace.sm),
      TextButton(
        onPressed:
            () => setState(() {
              _sentTo = null;
              _error = null;
              _countdown?.cancel();
              _resendIn = 0;
            }),
        child: const Text('Use a different email'),
      ),
    ];
  }

  List<Widget> _devForm(BuildContext context, {required bool canGoBack}) {
    final t = Theme.of(context).textTheme;
    return [
      Text('Development sign-in', style: t.titleMedium),
      const SizedBox(height: SfSpace.xs),
      Text(
        'For local testing only. Any email creates a private test account on your own server. '
        'There is no password.',
        style: t.bodyMedium,
      ),
      const SizedBox(height: SfSpace.md),
      _emailField(_signInDev),
      ..._errorText(context),
      const SizedBox(height: SfSpace.lg),
      PrimaryButton(label: 'Continue', onPressed: _signInDev, busy: _busy),
      if (canGoBack) ...[
        const SizedBox(height: SfSpace.sm),
        TextButton(
          onPressed:
              () => setState(() {
                _useDev = false;
                _error = null;
              }),
          child: const Text('Sign in with your account instead'),
        ),
      ],
    ];
  }
}

/// The server this app is talking to, with a way to change it.
class _ServerRow extends StatelessWidget {
  const _ServerRow({required this.address, required this.onChange});

  final String address;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Row(
      children: [
        const Icon(Icons.dns_outlined, size: 20, color: SfColors.textSecondary),
        const SizedBox(width: SfSpace.sm),
        Expanded(
          child: Text(
            'Server: $address',
            key: const Key('server-address'),
            style: t.bodyMedium,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (kDebugMode) TextButton(onPressed: onChange, child: const Text('Change server')),
      ],
    );
  }
}

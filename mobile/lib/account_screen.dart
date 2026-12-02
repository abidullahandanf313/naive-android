import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'account_api.dart';

const _accountScreenMethods = MethodChannel('com.naive/downloader');

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, required this.serverUrl});

  final String serverUrl;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final _email = TextEditingController();
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  final _code = TextEditingController();
  final _premiumKey = TextEditingController();
  String _step = 'email';
  Map<String, dynamic>? _user;
  Map<String, dynamic> _premium = const {'active': false};
  bool _loading = true;
  bool _busy = false;
  bool _hasPassword = true;
  bool _acceptedTerms = false;
  int _resendSeconds = 0;
  String? _error;
  Timer? _cooldown;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSession());
  }

  @override
  void dispose() {
    _cooldown?.cancel();
    _email.dispose();
    _name.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    _code.dispose();
    _premiumKey.dispose();
    super.dispose();
  }

  Future<void> _loadSession() async {
    if (AccountApi.parseBaseUrl(widget.serverUrl) == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'No valid HTTPS server address is configured. Set NAIVE_API_URL to your server URL.';
        });
      }
      return;
    }
    try {
      final response = await AccountApi.getMe(widget.serverUrl);
      if (!response.isSuccessful) {
        throw HttpException(
          '${response.body['error'] ?? 'Could not load your account.'} '
          '(HTTP ${response.statusCode})',
        );
      }
      if (!mounted) return;
      setState(() {
        _user = _asMap(response.body['user']);
        _premium = _asMap(response.body['premium']) ?? const {'active': false};
        _loading = false;
        _error = response.body['ready'] == false
            ? 'Account services are not configured on this server yet.'
            : null;
      });
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not load your account: $error';
        });
      }
    }
  }

  Map<String, dynamic>? _asMap(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : null;

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, Object?> body,
  ) async {
    final response = await AccountApi.post(widget.serverUrl, path, body);
    if (!response.isSuccessful) {
      throw HttpException(
        '${response.body['error'] ?? 'Request failed.'} '
        '(HTTP ${response.statusCode})',
      );
    }
    return response.body;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _startCooldown(Object? seconds) {
    _cooldown?.cancel();
    final duration = seconds is num ? seconds.toInt() : 45;
    setState(() => _resendSeconds = duration.clamp(1, 120));
    _cooldown = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendSeconds <= 1) {
        timer.cancel();
        setState(() => _resendSeconds = 0);
      } else {
        setState(() => _resendSeconds--);
      }
    });
  }

  Future<void> _checkEmail() => _run(() async {
    final email = _email.text.trim().toLowerCase();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      throw const FormatException('Please enter a valid email address.');
    }
    final result = await _post('/check', {'email': email});
    _email.text = email;
    if (result['exists'] == true) {
      setState(() {
        _hasPassword = result['password'] == true;
        _step = 'login';
      });
    } else {
      setState(() => _step = 'profile');
    }
  });

  Future<void> _login() => _run(() async {
    if (_password.text.isEmpty) {
      throw const FormatException('Please enter your password.');
    }
    final result = await _post('/login', {
      'email': _email.text,
      'password': _password.text,
    });
    await _setSignedIn(result);
  });

  Future<void> _startSignUp() => _run(() async {
    final name = _name.text.trim();
    if (name.isEmpty) throw const FormatException('Please enter your name.');
    if (_password.text.length < 8) {
      throw const FormatException('Your password needs at least 8 characters.');
    }
    if (_confirmPassword.text != _password.text) {
      throw const FormatException('Passwords do not match.');
    }
    if (!_acceptedTerms) {
      throw const FormatException('Please accept the terms to continue.');
    }
    final result = await _post('/signup/start', {
      'email': _email.text,
      'name': name,
      'password': _password.text,
    });
    _code.clear();
    setState(() => _step = 'signupCode');
    _startCooldown(result['wait']);
  });

  Future<void> _verifySignUp() => _run(() async {
    final code = _code.text.replaceAll(RegExp(r'\D'), '');
    if (code.length != 6) {
      throw const FormatException('Please enter the 6-digit code.');
    }
    final result = await _post('/signup/verify', {
      'email': _email.text,
      'name': _name.text.trim(),
      'password': _password.text,
      'code': code,
    });
    await _setSignedIn(result);
  });

  Future<void> _resendSignUp() => _run(() async {
    final result = await _post('/signup/start', {
      'email': _email.text,
      'name': _name.text.trim(),
      'password': _password.text,
    });
    _code.clear();
    _startCooldown(result['wait']);
  });

  Future<void> _startPasswordReset() => _run(() async {
    final result = await _post('/reset/start', {'email': _email.text});
    _code.clear();
    _password.clear();
    _confirmPassword.clear();
    setState(() => _step = 'reset');
    _startCooldown(result['wait']);
  });

  Future<void> _resetPassword() => _run(() async {
    final code = _code.text.replaceAll(RegExp(r'\D'), '');
    if (code.length != 6) {
      throw const FormatException('Please enter the 6-digit code.');
    }
    if (_password.text.length < 8) {
      throw const FormatException('Your password needs at least 8 characters.');
    }
    if (_confirmPassword.text != _password.text) {
      throw const FormatException('Passwords do not match.');
    }
    final result = await _post('/reset/verify', {
      'email': _email.text,
      'code': code,
      'password': _password.text,
    });
    await _setSignedIn(result);
  });

  Future<void> _resendReset() => _run(() async {
    final result = await _post('/reset/start', {'email': _email.text});
    _startCooldown(result['wait']);
  });

  Future<void> _setSignedIn(Map<String, dynamic> result) async {
    final user = _asMap(result['user']);
    if (user == null) {
      throw const FormatException('The server returned no account.');
    }
    final current = await AccountApi.getMe(widget.serverUrl);
    if (!current.isSuccessful) {
      throw HttpException(
        '${current.body['error'] ?? 'Could not load your account.'} '
        '(HTTP ${current.statusCode})',
      );
    }
    setState(() {
      _user = user;
      _premium = _asMap(current.body['premium']) ?? const {'active': false};
      _step = 'email';
      _password.clear();
      _confirmPassword.clear();
    });
  }

  Future<void> _logout() => _run(() async {
    Object? logoutError;
    try {
      await _post('/logout', const {});
    } on Object catch (error) {
      logoutError = error;
    }
    await AccountApi.clearCookie();
    setState(() {
      _user = null;
      _premium = const {'active': false};
      _step = 'email';
      _error = null;
    });
    if (logoutError != null) {
      throw HttpException(
        'Signed out on this device, but server logout failed: $logoutError',
      );
    }
  });

  Future<void> _redeemKey() => _run(() async {
    final code = _premiumKey.text.trim().toUpperCase();
    if (code.isEmpty) throw const FormatException('Enter a Premium key.');
    final result = await _post('/premium/redeem', {'code': code});
    _premiumKey.clear();
    setState(() {
      _premium = _asMap(result['premium']) ?? const {'active': false};
    });
  });

  Future<void> _openTerms() async {
    final base = AccountApi.parseBaseUrl(widget.serverUrl);
    if (base == null) {
      setState(
        () => _error = 'No valid HTTPS server address is configured. Set NAIVE_API_URL to your server URL.',
      );
      return;
    }
    try {
      await _accountScreenMethods.invokeMethod<void>('openUrl', {
        'url': base.resolve('/terms.html').toString(),
      });
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() => _error = error.message ?? 'Could not open the terms.');
      }
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    bool password = false,
    TextInputType? keyboardType,
    int? maxLength,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      obscureText: password,
      keyboardType: keyboardType,
      maxLength: maxLength,
      enabled: !_busy,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        border: const OutlineInputBorder(),
        counterText: '',
      ),
    ),
  );

  Widget _button(String label, VoidCallback action, {bool secondary = false}) {
    final style = secondary
        ? OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 13),
          )
        : FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 13),
            backgroundColor: const Color(0xff42bec7),
            foregroundColor: Colors.white,
          );
    if (secondary) {
      return OutlinedButton(
        onPressed: _busy ? null : action,
        style: style,
        child: Text(label),
      );
    }
    return FilledButton(
      onPressed: _busy ? null : action,
      style: style,
      child: _busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(label),
    );
  }

  Widget _flowContent() {
    switch (_step) {
      case 'login':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Welcome back',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 4),
            Text(_email.text),
            if (!_hasPassword)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'This account uses a social sign-in provider. Social sign-in is not available in the native app yet; use Forgot password to add an email password.',
                  style: TextStyle(color: Color(0xff555555)),
                ),
              ),
            const SizedBox(height: 16),
            _field(_password, 'Password', password: true),
            _button('Log in', _login),
            TextButton(
              onPressed: _busy ? null : _startPasswordReset,
              child: const Text('Forgot password?'),
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _step = 'email';
                      _error = null;
                    }),
              child: const Text('Use a different email'),
            ),
          ],
        );
      case 'profile':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Complete profile',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 4),
            Text('Creating an account for ${_email.text}'),
            const SizedBox(height: 16),
            _field(_name, 'Your name', maxLength: 60),
            _field(
              _password,
              'Password (at least 8 characters)',
              password: true,
            ),
            _field(_confirmPassword, 'Confirm password', password: true),
            CheckboxListTile(
              value: _acceptedTerms,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _acceptedTerms = value ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('I accept the '),
                  InkWell(
                    onTap: _openTerms,
                    child: const Text(
                      'Terms & Conditions',
                      style: TextStyle(
                        color: Color(0xff087ff5),
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _button('Continue', _startSignUp),
          ],
        );
      case 'signupCode':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Verify your email',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 4),
            Text('Enter the 6-digit code sent to ${_email.text}.'),
            const SizedBox(height: 16),
            _field(
              _code,
              'Verification code',
              keyboardType: TextInputType.number,
              maxLength: 6,
            ),
            _button('Create account', _verifySignUp),
            TextButton(
              onPressed: _busy || _resendSeconds > 0 ? null : _resendSignUp,
              child: Text(
                _resendSeconds > 0
                    ? 'Resend code in ${_resendSeconds}s'
                    : 'Resend code',
              ),
            ),
          ],
        );
      case 'reset':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Reset password',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 4),
            Text('Enter the 6-digit code sent to ${_email.text}.'),
            const SizedBox(height: 16),
            _field(
              _code,
              'Verification code',
              keyboardType: TextInputType.number,
              maxLength: 6,
            ),
            _field(
              _password,
              'New password (at least 8 characters)',
              password: true,
            ),
            _field(_confirmPassword, 'Confirm new password', password: true),
            _button('Reset password', _resetPassword),
            TextButton(
              onPressed: _busy || _resendSeconds > 0 ? null : _resendReset,
              child: Text(
                _resendSeconds > 0
                    ? 'Resend code in ${_resendSeconds}s'
                    : 'Resend code',
              ),
            ),
          ],
        );
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Log in or sign up',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 6),
            const Text('Enter your email to continue.'),
            const SizedBox(height: 18),
            _field(
              _email,
              'Email address',
              keyboardType: TextInputType.emailAddress,
            ),
            _button('Continue', _checkEmail),
          ],
        );
    }
  }

  Widget _profileContent() {
    final user = _user!;
    final active = _premium['active'] == true;
    final until = _premium['until']?.toString();
    final untilDate = until == null ? null : DateTime.tryParse(until);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CircleAvatar(
          radius: 30,
          backgroundColor: const Color(0xfffbe08a),
          child: Text(
            (user['name']?.toString().trim().characters.firstOrNull ?? 'N')
                .toUpperCase(),
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: Color(0xff1d1405),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          user['name']?.toString() ?? 'Your account',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(
          user['email']?.toString() ?? '',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xff555555)),
        ),
        const SizedBox(height: 18),
        Card(
          color: Colors.white,
          child: ListTile(
            leading: Icon(
              active ? Icons.workspace_premium : Icons.person_outline,
              color: active ? const Color(0xffbd861b) : const Color(0xff555555),
            ),
            title: Text(active ? 'Premium active' : 'Free account'),
            subtitle: active && untilDate != null
                ? Text(
                    'Premium until ${untilDate.year}-'
                    '${untilDate.month.toString().padLeft(2, '0')}-'
                    '${untilDate.day.toString().padLeft(2, '0')}',
                  )
                : null,
          ),
        ),
        const SizedBox(height: 16),
        _field(
          _premiumKey,
          'Premium key',
          hint: 'NAIVE-XXXX-XXXX-XXXX',
          maxLength: 40,
        ),
        _button('Activate Premium key', _redeemKey),
        const SizedBox(height: 10),
        _button('Log out', _logout, secondary: true),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xfff5f5f5),
      appBar: AppBar(
        title: const Text('Account'),
        backgroundColor: const Color(0xfff5f5f5),
        surfaceTintColor: Colors.transparent,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: [
                if (_error != null) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xffffecea),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: Color(0xff9f241b)),
                    ),
                  ),
                ],
                if (_user == null) _flowContent() else _profileContent(),
              ],
            ),
    );
  }
}

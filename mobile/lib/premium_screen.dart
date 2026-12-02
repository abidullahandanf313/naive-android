import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'account_screen.dart';
import 'account_api.dart';

const _accountMethods = MethodChannel('com.naive/downloader');

class PremiumScreen extends StatelessWidget {
  const PremiumScreen({super.key, required this.serverUrl});

  final String serverUrl;

  static const _features = <(String, String, String)>[
    ('Facebook downloads', 'Not included', 'Included'),
    ('YouTube downloads', 'Not included', 'Included'),
    ('TikTok downloads', 'Included', 'Included'),
    ('Instagram downloads', 'Not included', 'Included'),
    ('Unlimited downloads', 'TikTok only', 'Included'),
    ('HD and standard video', 'Included', 'Included'),
    ('Up to 8K video', 'Not included', 'Included'),
    ('Guaranteed audio', 'Not included', 'Included'),
    ('Basic audio quality', 'Included', 'Included'),
    ('Audio up to 320 kbps', 'Not included', 'Included'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xfff5f5f5),
      appBar: AppBar(
        title: const Text('Premium'),
        backgroundColor: const Color(0xfff5f5f5),
        surfaceTintColor: Colors.transparent,
        actions: [
          IconButton(
            tooltip: 'Account',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => AccountScreen(serverUrl: serverUrl),
              ),
            ),
            icon: const Icon(Icons.account_circle_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
        children: [
          const Text(
            'Choose Your Experience',
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          const Text(
            'Free vs Premium. Everything in Naive keeps working as it does today.',
            style: TextStyle(color: Color(0xff555555), fontSize: 16),
          ),
          const SizedBox(height: 18),
          _PlanCard(
            title: 'Free',
            price: r'$0',
            detail: 'forever',
            description: 'Essential features for everyday use.',
            onPressed: () => Navigator.pop(context),
          ),
          const SizedBox(height: 12),
          _PlanCard(
            title: 'Premium',
            price: r'$0.36',
            detail: '/ month',
            description: 'Unlock the complete experience.',
            recommended: true,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => UpgradeRequestScreen(serverUrl: serverUrl),
              ),
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            'Compare plans',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          const Text(
            'Plans and prices may change when Premium launches.',
            style: TextStyle(color: Color(0xff666666)),
          ),
          const SizedBox(height: 12),
          for (final feature in _features)
            _FeatureRow(
              label: feature.$1,
              free: feature.$2,
              premium: feature.$3,
            ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.title,
    required this.price,
    required this.detail,
    required this.description,
    required this.onPressed,
    this.recommended = false,
  });

  final String title;
  final String price;
  final String detail;
  final String description;
  final VoidCallback onPressed;
  final bool recommended;

  @override
  Widget build(BuildContext context) {
    final accent = recommended
        ? const Color(0xffd9a431)
        : const Color(0xff42bec7);
    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: recommended
              ? const Color(0xffd9a431)
              : const Color(0xffdddddd),
          width: recommended ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (recommended)
                  const Chip(
                    label: Text('Recommended'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  price,
                  style: const TextStyle(
                    fontSize: 30,
                    height: 1,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 6),
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(detail, style: const TextStyle(fontSize: 15)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(description, style: const TextStyle(color: Color(0xff555555))),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.white,
                ),
                onPressed: onPressed,
                child: Text(recommended ? 'Request Upgrade' : 'Continue free'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.label,
    required this.free,
    required this.premium,
  });

  final String label;
  final String free;
  final String premium;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xffe3e3e3))),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Text(label, style: const TextStyle(fontSize: 14)),
          ),
          Expanded(
            flex: 3,
            child: Text(
              free,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: Color(0xff555555)),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              premium,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: Color(0xff287f55),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class UpgradeRequestScreen extends StatefulWidget {
  const UpgradeRequestScreen({super.key, required this.serverUrl});

  final String serverUrl;

  @override
  State<UpgradeRequestScreen> createState() => _UpgradeRequestScreenState();
}

class _UpgradeRequestScreenState extends State<UpgradeRequestScreen> {
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _descriptionController = TextEditingController();
  bool _acceptedTerms = false;
  bool _sending = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Uri? _serverUri() {
    return AccountApi.parseBaseUrl(widget.serverUrl);
  }

  Future<void> _openTerms() async {
    final uri = _serverUri();
    if (uri == null) {
      setState(() {
        _error = 'No valid HTTPS server address is configured. Set NAIVE_API_URL to your server URL.';
      });
      return;
    }
    try {
      await _accountMethods.invokeMethod<void>('openUrl', {
        'url': uri.resolve('/terms.html').toString(),
      });
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() => _error = error.message ?? 'Could not open the terms.');
      }
    }
  }

  Future<void> _submit() async {
    final name = _nameController.text.trim();
    final phone = _phoneController.text.trim();
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (name.isEmpty) {
      setState(() => _error = 'Please enter your name.');
      return;
    }
    if (digits.length < 10 || digits.length > 15) {
      setState(
        () => _error =
            'Please enter a valid WhatsApp number (at least 10 digits).',
      );
      return;
    }
    if (!_acceptedTerms) {
      setState(() => _error = 'Please accept the terms to continue.');
      return;
    }
    final uri = _serverUri();
    if (uri == null) {
      setState(
        () => _error = 'No valid HTTPS server address is configured. Set NAIVE_API_URL to your server URL.',
      );
      return;
    }

    setState(() {
      _sending = true;
      _error = null;
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.postUrl(uri.resolve('/api/upgrade-request'));
      request.headers.contentType = ContentType.json;
      request.write(
        jsonEncode({
          'name': name,
          'whatsapp': phone,
          'description': _descriptionController.text.trim(),
          'website': '',
        }),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 25),
      );
      final body = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 10));
      final result = jsonDecode(body) as Map<String, dynamic>;
      if (response.statusCode >= 300 || result['ok'] != true) {
        throw HttpException(
          '${result['error'] ?? 'Could not send your request.'} '
          '(HTTP ${response.statusCode})',
        );
      }
      if (mounted) setState(() => _sent = true);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not send your request: $error');
      }
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_sent) {
      return Scaffold(
        backgroundColor: const Color(0xfff5f5f5),
        appBar: AppBar(
          title: const Text('Request Upgrade'),
          backgroundColor: const Color(0xfff5f5f5),
          surfaceTintColor: Colors.transparent,
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.check_circle_outline_rounded,
                  color: Color(0xff35a66f),
                  size: 64,
                ),
                const SizedBox(height: 14),
                const Text(
                  'Request Sent!',
                  style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  'Thank you, ${_nameController.text.trim()}. You will be contacted on WhatsApp.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () =>
                      Navigator.of(context).popUntil((route) => route.isFirst),
                  child: const Text('Done'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xfff5f5f5),
      appBar: AppBar(
        title: const Text('Request Upgrade'),
        backgroundColor: const Color(0xfff5f5f5),
        surfaceTintColor: Colors.transparent,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
        children: [
          const Text(
            'Request Upgrade',
            style: TextStyle(fontSize: 27, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          const Text(
            'Leave your details and we will contact you on WhatsApp.',
            style: TextStyle(color: Color(0xff555555), fontSize: 15),
          ),
          const SizedBox(height: 22),
          TextField(
            controller: _nameController,
            maxLength: 80,
            textCapitalization: TextCapitalization.words,
            enabled: !_sending,
            decoration: const InputDecoration(
              labelText: 'Type your name',
              hintText: 'e.g. John Doe',
              border: OutlineInputBorder(),
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _phoneController,
            maxLength: 24,
            keyboardType: TextInputType.phone,
            enabled: !_sending,
            decoration: const InputDecoration(
              labelText: 'WhatsApp number',
              hintText: 'Include your country code',
              helperText: 'At least 10 digits, with your country code.',
              border: OutlineInputBorder(),
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _descriptionController,
            maxLength: 500,
            minLines: 3,
            maxLines: 5,
            enabled: !_sending,
            decoration: const InputDecoration(
              labelText: 'Description (optional)',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
          CheckboxListTile(
            value: _acceptedTerms,
            onChanged: _sending
                ? null
                : (value) => setState(() => _acceptedTerms = value ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'I agree to receive messages on WhatsApp and accept ',
                ),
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
                const Text('.'),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: Color(0xffb42318))),
          ],
          const SizedBox(height: 14),
          FilledButton(
            onPressed: _sending ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xff42bec7),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: _sending
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Send Request'),
          ),
        ],
      ),
    );
  }
}

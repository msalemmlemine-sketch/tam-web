import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import '../../repositories/user_repository.dart';
import '../../services/auth_service.dart';
import '../../services/cloud_config.dart';
import '../auth_gate.dart';
import 'change_password_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.auth});

  final AuthService? auth;
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final _auth = widget.auth ?? AuthService();
  final _usernameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _loading = false;
  bool _obscure = true;
  bool _rememberDevice = false;
  bool _savePassword = false;
  String? _error;

  Future<void> _submit() async {
    if (_loading || !_formKey.currentState!.validate()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final submittedUsername = _usernameCtrl.text;
    final submittedPassword = _passwordCtrl.text;
    late final ({LoginResult result, AppUser? user}) outcome;
    try {
      outcome = await _auth.login(
        submittedUsername.trim(),
        submittedPassword,
        rememberDevice: _rememberDevice,
      );
    } catch (_) {
      if (mounted)
        setState(() {
          _loading = false;
          _error = 'تعذّر تسجيل الدخول. أعد المحاولة.';
        });
      return;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
    });
    switch (outcome.result) {
      case LoginResult.success:
        TextInput.finishAutofillContext(
          shouldSave: _savePassword &&
              _usernameCtrl.text == submittedUsername &&
              _passwordCtrl.text == submittedPassword,
        );
        Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const AuthGate()));
        break;
      case LoginResult.mustChangePassword:
        TextInput.finishAutofillContext(shouldSave: false);
        Navigator.of(context).pushReplacement(MaterialPageRoute(
            builder: (_) => ChangePasswordScreen(userId: outcome.user!.id)));
        break;
      case LoginResult.wrongPassword:
        setState(() => _error = 'اسم المستخدم أو كلمة المرور غير صحيحة');
        break;
      case LoginResult.locked:
        setState(() => _error =
            'تم قفل الحساب مؤقتًا بسبب محاولات فاشلة متكررة — حاول لاحقًا');
        break;
    }
  }

  @override
  void dispose() {
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                children: [
                  Container(
                    width: 100,
                    height: 100,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                        color: scheme.primaryContainer, shape: BoxShape.circle),
                    child: ClipOval(
                        child:
                            Image.asset('assets/icon.png', fit: BoxFit.cover)),
                  ),
                  const SizedBox(height: 20),
                  Text('سجل تحالف أساتذة موريتانيا',
                      textAlign: TextAlign.center,
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w900)),
                  const SizedBox(height: 6),
                  Text('إدارة المنتسبين والاشتراكات والصندوق',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium),
                  const SizedBox(height: 28),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Form(
                        key: _formKey,
                        child: AutofillGroup(
                          onDisposeAction: AutofillContextAction.cancel,
                          child: Column(
                            children: [
                              TextFormField(
                                controller: _usernameCtrl,
                                autofillHints: const [AutofillHints.username],
                                textDirection: TextDirection.ltr,
                                decoration: const InputDecoration(
                                    labelText: 'اسم المستخدم أو الدليل المالي',
                                    prefixIcon: Icon(Icons.person_outline)),
                                validator: (v) => v == null || v.trim().isEmpty
                                    ? 'أدخل اسم المستخدم'
                                    : null,
                              ),
                              const SizedBox(height: 14),
                              TextFormField(
                                controller: _passwordCtrl,
                                autofillHints: const [AutofillHints.password],
                                autocorrect: false,
                                enableSuggestions: false,
                                obscureText: _obscure,
                                textDirection: TextDirection.ltr,
                                decoration: InputDecoration(
                                    labelText: 'كلمة المرور',
                                    prefixIcon: const Icon(Icons.lock_outline),
                                    suffixIcon: IconButton(
                                        onPressed: () => setState(
                                            () => _obscure = !_obscure),
                                        icon: Icon(_obscure
                                            ? Icons.visibility_outlined
                                            : Icons.visibility_off_outlined))),
                                validator: (v) => v == null || v.isEmpty
                                    ? 'أدخل كلمة المرور'
                                    : null,
                                onFieldSubmitted: (_) => _submit(),
                              ),
                              CheckboxListTile(
                                value: _rememberDevice,
                                contentPadding: EdgeInsets.zero,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                title:
                                    const Text('أبقني مسجّلًا على هذا الجهاز'),
                                subtitle: const Text(
                                    'فعّل الخيار على جهازك الشخصي فقط.'),
                                onChanged: _loading
                                    ? null
                                    : (value) => setState(
                                          () =>
                                              _rememberDevice = value ?? false,
                                        ),
                              ),
                              if (!kIsWeb) CheckboxListTile(
                                value: _savePassword,
                                contentPadding: EdgeInsets.zero,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                title: const Text(
                                    'حفظ كلمة المرور في مدير أندرويد'),
                                subtitle: const Text(
                                    'يلزم تفعيل خدمة الملء التلقائي في أندرويد.'),
                                onChanged: _loading
                                    ? null
                                    : (value) => setState(() {
                                          _savePassword = value ?? false;
                                        }),
                              ),
                              if (_error != null) ...[
                                const SizedBox(height: 14),
                                Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                        color: scheme.errorContainer,
                                        borderRadius:
                                            BorderRadius.circular(14)),
                                    child: Text(_error!,
                                        style: TextStyle(
                                            color: scheme.onErrorContainer))),
                              ],
                              const SizedBox(height: 20),
                              FilledButton.icon(
                                onPressed: _loading ? null : _submit,
                                icon: _loading
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2))
                                    : const Icon(Icons.login_rounded),
                                label: Text(_loading
                                    ? 'جارٍ التحقق...'
                                    : 'تسجيل الدخول'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                      CloudConfig.enabled
                          ? 'الحسابات والبيانات المشتركة محفوظة عبر Supabase'
                          : 'نسخة محلية تجريبية · لا تستخدم كلمة مرور حساب الإنتاج',
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

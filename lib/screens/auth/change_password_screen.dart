import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/auth_service.dart';
import '../../services/permission_service.dart';
import '../auth_gate.dart';

class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({
    super.key,
    required this.userId,
    this.isForced = true,
    this.authService,
  });

  final int userId;
  final bool isForced;
  final AuthService? authService;

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  late final _auth = widget.authService ?? AuthService();
  final _formKey = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _working = false;
  bool _offerSave = false;
  bool _requiresRefresh = false;
  bool _unknown = false;
  bool _forceCurrent = false;
  String? _error;

  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get _needsCurrent => !widget.isForced || _forceCurrent;

  String _message(PasswordChangeFailure reason) => switch (reason) {
        PasswordChangeFailure.currentPasswordIncorrect =>
          'كلمة المرور الحالية غير صحيحة.',
        PasswordChangeFailure.currentPasswordRequired =>
          'يتطلب الخادم إدخال كلمة المرور الحالية.',
        PasswordChangeFailure.tooManyAttempts =>
          'محاولات كثيرة. انتظر بضع دقائق قبل المحاولة مرة أخرى.',
        PasswordChangeFailure.sessionChanged =>
          'تغيّرت الجلسة. سجّل الدخول إلى الحساب المطلوب مجددًا.',
        PasswordChangeFailure.invalidNewPassword =>
          'اختر كلمة مرور قوية تختلف عن الحالية.',
        PasswordChangeFailure.reauthenticationRequired =>
          'يتطلب الخادم تسجيل الدخول مجددًا قبل التغيير.',
        PasswordChangeFailure.verificationUnavailable =>
          'تعذّر التحقق الآمن من كلمة المرور الحالية. تحقق من الاتصال أو راجع المسؤول.',
        PasswordChangeFailure.outcomeUnknown =>
          'لم يصل تأكيد من الخادم. ربما حُفظت الكلمة الجديدة؛ لا تُعِد العملية قبل التحقق بتسجيل الدخول.',
      };

  Future<void> _submit() async {
    if (_working ||
        _requiresRefresh ||
        _unknown ||
        _formKey.currentState?.validate() != true) return;
    final offerSave = _android && _offerSave;
    final nextPassword = _new.text;
    final oldPassword = _needsCurrent ? _current.text : '';
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final result = await _auth.changePassword(
        widget.userId,
        nextPassword,
        currentPassword: oldPassword,
        allowTemporaryOnboarding: widget.isForced && !_forceCurrent,
      );
      if (!mounted) return;
      // Only the username and new password are in the autofill context.
      TextInput.finishAutofillContext(
        shouldSave: offerSave &&
            _new.text == nextPassword &&
            PermissionService.currentUser?.id == widget.userId,
      );
      FocusScope.of(context).unfocus();
      _current.clear();
      _new.clear();
      _confirm.clear();
      if (result == PasswordChangeResult.changedNeedsRefresh) {
        setState(() {
          _working = false;
          _requiresRefresh = true;
        });
        return;
      }
      final messenger = ScaffoldMessenger.of(context);
      if (widget.isForced || !Navigator.of(context).canPop()) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const AuthGate()),
          (_) => false,
        );
      } else {
        Navigator.of(context).pop();
      }
      messenger.showSnackBar(
          const SnackBar(content: Text('تغيّرت كلمة المرور بنجاح.')));
    } on PasswordChangeException catch (failure) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _unknown = failure.reason == PasswordChangeFailure.outcomeUnknown;
        if (failure.reason == PasswordChangeFailure.currentPasswordRequired)
          _forceCurrent = true;
        _error = _message(failure.reason);
      });
      if (_unknown) TextInput.finishAutofillContext(shouldSave: false);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _error = 'تعذّر إكمال العملية. أعد المحاولة بعد التحقق من الجلسة.';
      });
    }
  }

  Future<void> _returnToLogin() async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await _auth.logout();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AuthGate()),
        (_) => false,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _error = 'تعذّر إنهاء الجلسة. حاول مرة أخرى.';
      });
    }
  }

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final account = PermissionService.currentUser;
    final username = account?.id == widget.userId ? account?.username : null;
    return PopScope(
      canPop: !_working && !widget.isForced,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('تغيير كلمة المرور'),
          automaticallyImplyLeading: !widget.isForced,
        ),
        body: AutofillGroup(
          onDisposeAction: AutofillContextAction.cancel,
          child: Form(
            key: _formKey,
            child: IgnorePointer(
              ignoring: _working,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (_requiresRefresh) ...[
                    const Text(
                        'تغيّرت كلمة المرور، لكن تحديث الجلسة لم يكتمل. سجّل الدخول باستخدام الكلمة الجديدة. إذا استمر طلب التغيير، راجع المسؤول.'),
                    const SizedBox(height: 16),
                  ] else if (!_unknown) ...[
                    if (widget.isForced)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 16),
                        child: Text('غيّر كلمة المرور المؤقتة قبل المتابعة.'),
                      ),
                    if (username != null)
                      TextFormField(
                        initialValue: username,
                        readOnly: true,
                        enableInteractiveSelection: false,
                        autofillHints: const [AutofillHints.username],
                        decoration:
                            const InputDecoration(labelText: 'اسم المستخدم'),
                      ),
                    const SizedBox(height: 12),
                    if (_needsCurrent)
                      TextFormField(
                        controller: _current,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                            labelText: 'كلمة المرور الحالية'),
                        validator: (value) => value?.isNotEmpty == true
                            ? null
                            : 'أدخل كلمة المرور الحالية.',
                      ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _new,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      autofillHints: const [AutofillHints.newPassword],
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                          labelText: 'كلمة المرور الجديدة'),
                      validator: (value) => (value?.length ?? 0) < 8
                          ? 'أدخل 8 أحرف على الأقل.'
                          : value == _current.text
                              ? 'اختر كلمة تختلف عن الحالية.'
                              : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _confirm,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                          labelText: 'تأكيد كلمة المرور الجديدة'),
                      validator: (value) => value == _new.text
                          ? null
                          : 'كلمتا المرور غير متطابقتين.',
                    ),
                    if (_android)
                      CheckboxListTile(
                        value: _offerSave,
                        onChanged: _working
                            ? null
                            : (value) =>
                                setState(() => _offerSave = value ?? false),
                        title: const Text(
                            'اعرض حفظ الكلمة الجديدة في مدير كلمات مرور أندرويد'),
                        subtitle:
                            const Text('اختياري. لا تستخدمه على جهاز مشترك.'),
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                      ),
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: _working ? null : _submit,
                      child: const Text('حفظ كلمة المرور الجديدة'),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                  ],
                  if (_working) const LinearProgressIndicator(),
                  if (_requiresRefresh || _unknown || widget.isForced)
                    TextButton(
                      onPressed: _working ? null : _returnToLogin,
                      child: const Text('العودة إلى تسجيل الدخول'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

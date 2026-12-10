import 'package:flutter/material.dart';

import '../repositories/user_repository.dart';
import '../services/auth_service.dart';
import 'auth/change_password_screen.dart';
import 'auth/login_screen.dart';
import 'root_shell.dart';

/// يقرر عند فتح التطبيق: هل هناك جلسة نشطة (يذهب للواجهة الرئيسية)
/// أم يجب تسجيل الدخول من جديد (لا توجد جلسة، أو انتهت بسبب الخمول).
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  final _auth = AuthService();
  late Future<AppUser?> _sessionValid;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sessionValid = _check();
  }

  Future<AppUser?> _check() async {
    if (!await _auth.hasActiveSession()) return null;
    if (await _auth.isSessionExpired()) {
      await _auth.logout();
      return null;
    }
    // A network/storage exception is not proof that the user signed out.
    // The error view blocks privileged screens without deleting the session.
    final user = await _auth.currentUser();
    if (user == null || !user.isActive) {
      await _auth.logout();
      return null;
    }
    await _auth.refreshActivity();
    return user;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() => _sessionValid = _check());
    } else if (state == AppLifecycleState.paused) {
      _auth.refreshActivity();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AppUser?>(
      future: _sessionValid,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                        'تعذّر التحقّق من الجلسة. تحقق من الإنترنت ثم أعد المحاولة.'),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => setState(() => _sessionValid = _check()),
                      child: const Text('إعادة المحاولة'),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        _sessionValid =
                            _auth.logout().then<AppUser?>((_) => null);
                      }),
                      child: const Text('تسجيل الخروج'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        final user = snapshot.data;
        if (user == null) return const LoginScreen();
        if (user.mustChangePassword)
          return ChangePasswordScreen(userId: user.id);
        return RootShell(key: ValueKey((user.id, user.role)));
      },
    );
  }
}

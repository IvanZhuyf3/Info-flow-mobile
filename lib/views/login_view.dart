import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/app_chrome.dart';
import 'app_information_view.dart';
import 'settings_view.dart';

class LoginView extends StatefulWidget {
  const LoginView({super.key, this.showConnectionSettings = false});

  final bool showConnectionSettings;

  @override
  State<LoginView> createState() => _LoginViewState();
}

class _LoginViewState extends State<LoginView> {
  final _passwordController = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: AppGradients.background(context)),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                  decoration: BoxDecoration(
                    color: context.appColors.surface.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(AppRadius.hero),
                    border: Border.all(color: context.appColors.line),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const AppBrandMark(size: 64),
                      const SizedBox(height: 18),
                      Text('Info Flow', style: theme.textTheme.headlineSmall),
                      const SizedBox(height: 6),
                      Text(
                        '登录后连接你的私人推荐后端',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 28),
                      TextField(
                        controller: _passwordController,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: '密码',
                          prefixIcon: Icon(Icons.lock_outline_rounded),
                        ),
                        onSubmitted: (_) => _login(),
                      ),
                      const SizedBox(height: 16),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Text(
                            _error!,
                            style: TextStyle(
                              color: theme.colorScheme.error,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _submitting ? null : _login,
                          child: _submitting
                              ? SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: theme.colorScheme.onPrimary,
                                  ),
                                )
                              : const Text('登录'),
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (widget.showConnectionSettings)
                        TextButton(
                          onPressed: _submitting ? null : _changeConnection,
                          child: const Text('连接设置'),
                        )
                      else
                        const AppInformationLinks(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _changeConnection() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const SettingsView(connectionOnly: true),
      ),
    );
    if (saved == true && mounted) {
      await context.read<AuthProvider>().checkStatus();
    }
  }

  Future<void> _login() async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    final result = await context.read<AuthProvider>().login(
      _passwordController.text,
    );
    if (!mounted) return;
    setState(() {
      _submitting = false;
      _error = switch (result) {
        LoginResult.signedIn => null,
        LoginResult.invalidPassword => '密码错误，请重试。',
        LoginResult.forbidden => '后端拒绝了登录请求，请检查连接权限。',
        LoginResult.rateLimited => '登录尝试过于频繁，请稍后重试。',
        LoginResult.serverUnavailable => '后端暂时无法登录，请稍后重试。',
        LoginResult.timedOut => '登录请求超时，请重试。',
        LoginResult.unreachable => '无法连接后端，请检查连接设置。',
      };
    });
  }
}

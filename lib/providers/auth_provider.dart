import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/client.dart';
import '../api/auth_api.dart';

enum LoginResult {
  signedIn,
  invalidPassword,
  forbidden,
  rateLimited,
  serverUnavailable,
  timedOut,
  unreachable,
}

class AuthProvider extends ChangeNotifier {
  final AuthApi _authApi;

  bool _authenticated = false;
  bool _authEnabled = false;
  bool _loading = true;
  bool _needsLogin = false;

  AuthProvider(ApiClient client) : _authApi = AuthApi(client);

  bool get authenticated => _authenticated;
  bool get authEnabled => _authEnabled;
  bool get loading => _loading;
  bool get needsLogin => _needsLogin;

  Future<void> checkStatus() async {
    _loading = true;
    notifyListeners();
    try {
      final status = await _authApi.status();
      if (status['enabled'] case final bool enabled) {
        _authEnabled = enabled;
        _authenticated = !enabled || status['authenticated'] == true;
        _needsLogin = _authEnabled && !_authenticated;
      }
    } catch (_) {}
    _loading = false;
    notifyListeners();
  }

  Future<LoginResult> login(String password) async {
    try {
      final result = await _authApi.login(password);
      if (result['ok'] == true) {
        _authenticated = true;
        _needsLogin = false;
        notifyListeners();
        return LoginResult.signedIn;
      }
      return result['ok'] == false
          ? LoginResult.invalidPassword
          : LoginResult.serverUnavailable;
    } catch (error) {
      return switch (error) {
        ApiException(statusCode: 401) => LoginResult.invalidPassword,
        ApiException(statusCode: 403) => LoginResult.forbidden,
        ApiException(statusCode: 429) => LoginResult.rateLimited,
        ApiException() || FormatException() => LoginResult.serverUnavailable,
        TimeoutException() => LoginResult.timedOut,
        _ => LoginResult.unreachable,
      };
    }
  }

  Future<void> logout() async {
    await _authApi.logout();
    _authenticated = false;
    _needsLogin = _authEnabled;
    notifyListeners();
  }
}

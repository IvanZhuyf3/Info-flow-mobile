import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openbiliclaw_app/api/client.dart';
import 'package:openbiliclaw_app/providers/auth_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'login distinguishes rejected credentials from connection errors',
    () async {
      SharedPreferences.setMockInitialValues({});
      var handler = (http.Request _) async => http.Response('{}', 401);
      final client = ApiClient(
        directClientFactory: () => MockClient((request) => handler(request)),
      );
      final auth = AuthProvider(client);
      addTearDown(auth.dispose);

      expect(await auth.login('secret'), LoginResult.invalidPassword);
      handler = (_) async => http.Response('{}', 429);
      expect(await auth.login('secret'), LoginResult.rateLimited);
      handler = (_) async => http.Response('{}', 503);
      expect(await auth.login('secret'), LoginResult.serverUnavailable);
      handler = (_) async => throw TimeoutException('no response');
      expect(await auth.login('secret'), LoginResult.timedOut);
      handler = (_) async => throw http.ClientException('connection reset');
      expect(await auth.login('secret'), LoginResult.unreachable);
      handler = (_) async => http.Response('{"ok":true}', 200);
      expect(await auth.login('secret'), LoginResult.signedIn);
    },
  );

  test(
    'transient status failure keeps an outstanding sign-in requirement',
    () async {
      var offline = false;
      final auth = AuthProvider(
        ApiClient(
          directClientFactory: () => MockClient((_) async {
            if (offline) throw TimeoutException('no response');
            return http.Response('{"enabled":true,"authenticated":false}', 200);
          }),
        ),
      );
      addTearDown(auth.dispose);

      await auth.checkStatus();
      expect(auth.needsLogin, isTrue);
      offline = true;
      await auth.checkStatus();
      expect(auth.needsLogin, isTrue);
      expect(auth.loading, isFalse);
    },
  );
}

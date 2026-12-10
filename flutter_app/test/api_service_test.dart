import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:studi_plan/services/api_service.dart';

/// Runs [body] with every top-level `http.*` call answered by [handler] and
/// returns the result together with the requests the service sent.
Future<(T, List<http.Request>)> withServer<T>(
  Future<http.Response> Function(http.Request request) handler,
  Future<T> Function() body,
) async {
  final requests = <http.Request>[];
  final client = MockClient((request) {
    requests.add(request);
    return handler(request);
  });
  final result = await http.runWithClient(body, () => client);
  return (result, requests);
}

http.Response json(Object body, int status) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  const api = ApiService('http://server.test');

  group('ApiService.checkNewPassword', () {
    test('rejects missing and too short passwords', () {
      expect(ApiService.checkNewPassword(null), isNotNull);
      expect(ApiService.checkNewPassword('1234567'), isNotNull);
    });

    test('accepts the minimum length', () {
      expect(ApiService.checkNewPassword('12345678'), isNull);
    });
  });

  group('ApiService.login', () {
    test('returns the session on 200 and omits an empty password', () async {
      final (result, requests) = await withServer(
        (_) async => json({'token': 't1', 'username': 'Alice'}, 200),
        () => api.login('Alice', ''),
      );

      expect(result.isSuccess, isTrue);
      expect(result.data!['token'], 't1');
      expect(requests.single.method, 'POST');
      expect(requests.single.url.toString(), 'http://server.test/api/login');
      expect(jsonDecode(requests.single.body), {'username': 'Alice'});
    });

    test('sends the password when given', () async {
      final (_, requests) = await withServer(
        (_) async => json({'token': 't1'}, 200),
        () => api.login('Alice', 'geheim123'),
      );

      expect(jsonDecode(requests.single.body), {
        'username': 'Alice',
        'password': 'geheim123',
      });
    });

    test('reports requiresPassword on 401 with that flag', () async {
      final (result, _) = await withServer(
        (_) async => json({'requiresPassword': true}, 401),
        () => api.login('Alice', null),
      );

      expect(result.requiresPassword, isTrue);
      expect(result.isSuccess, isFalse);
      expect(result.error, isNull);
    });

    test('reports a wrong password on any other 401', () async {
      final (result, _) = await withServer(
        (_) async => json({'error': 'nope'}, 401),
        () => api.login('Alice', 'falsch'),
      );

      expect(result.requiresPassword, isFalse);
      expect(result.error, 'Falsches Passwort');
    });

    test('passes the server message through on 429', () async {
      final (result, _) = await withServer(
        (_) async => json({'error': 'Zu viele Versuche'}, 429),
        () => api.login('Alice', 'x'),
      );

      expect(result.error, 'Zu viele Versuche');
    });

    test('reports 404 as HTTP status, not as server message', () async {
      final (result, _) = await withServer(
        (_) async => json({'error': 'Not found'}, 404),
        () => api.login('Bob', 'x'),
      );

      expect(result.error, 'HTTP 404');
    });

    test('turns a network failure into an error result', () async {
      final (result, _) = await withServer(
        (_) async => throw http.ClientException('offline'),
        () => api.login('Alice', 'x'),
      );

      expect(result.isSuccess, isFalse);
      expect(result.error, contains('offline'));
    });
  });

  group('ApiService plan calls', () {
    test('getPlan encodes the user name and sends the token', () async {
      final (result, requests) = await withServer(
        (_) async => json({'semesters': []}, 200),
        () => api.getPlan('Anna Lena/1', 'tok'),
      );

      expect(result.data, {'semesters': []});
      final request = requests.single;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/plan/Anna%20Lena%2F1');
      expect(request.headers['Authorization'], 'Bearer tok');
    });

    test('getPlan reports a non-200 status', () async {
      final (result, _) = await withServer(
        (_) async => http.Response('', 401),
        () => api.getPlan('Alice', 'old'),
      );

      expect(result.error, 'HTTP 401');
    });

    test('savePlan posts the plan as JSON with the token', () async {
      final plan = {
        'semesters': [
          {'id': 's1', 'name': 'WS 26/27'},
        ],
      };
      final (result, requests) = await withServer(
        (_) async => http.Response('', 200),
        () => api.savePlan('Alice', 'tok', plan),
      );

      expect(result.isSuccess, isTrue);
      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/api/plan/Alice');
      expect(request.headers['Authorization'], 'Bearer tok');
      expect(request.headers['Content-Type'], startsWith('application/json'));
      expect(jsonDecode(request.body), plan);
    });

    test('savePlan reports server errors', () async {
      final (result, _) = await withServer(
        (_) async => http.Response('boom', 500),
        () => api.savePlan('Alice', 'tok', const {}),
      );

      expect(result.isSuccess, isFalse);
      expect(result.error, 'HTTP 500');
    });
  });

  group('ApiService user management', () {
    test('getUsers returns the names', () async {
      final (result, requests) = await withServer(
        (_) async => json(['Alice', 'Bob'], 200),
        () => api.getUsers(),
      );

      expect(result.data, ['Alice', 'Bob']);
      expect(requests.single.headers.containsKey('Authorization'), isFalse);
    });

    test('createUser accepts 201 and passes conflicts through', () async {
      final (created, _) = await withServer(
        (_) async => json({'token': 't'}, 201),
        () => api.createUser('Neu', 'langesPasswort'),
      );
      expect(created.data, {'token': 't'});

      final (conflict, _) = await withServer(
        (_) async => json({'error': 'Benutzer existiert bereits'}, 409),
        () => api.createUser('Alice', 'langesPasswort'),
      );
      expect(conflict.error, 'Benutzer existiert bereits');
    });

    test('deleteUser sends DELETE with the token', () async {
      final (result, requests) = await withServer(
        (_) async => http.Response('{}', 200),
        () => api.deleteUser('Alice', 'tok'),
      );

      expect(result.isSuccess, isTrue);
      expect(requests.single.method, 'DELETE');
      expect(requests.single.url.path, '/api/users/Alice');
      expect(requests.single.headers['Authorization'], 'Bearer tok');
    });

    test('deleteUser falls back to the status for a non-JSON body', () async {
      final (result, _) = await withServer(
        (_) async => http.Response('<html>', 502),
        () => api.deleteUser('Alice', 'tok'),
      );

      expect(result.error, 'HTTP 502');
    });
  });
}

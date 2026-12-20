import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';

import 'protocol.dart';

/// Raised when the shop server can't be reached or refuses a request.
class ServerException implements Exception {
  final String message;
  ServerException(this.message);
  @override
  String toString() => message;
}

/// Calls one operation on the shop server.
class ServerClient {
  ServerClient(this.url, this.code);
  final String url;
  final String code;
  final _http = http.Client();

  Future<Object?> call(String op, Map<String, Object?> args, {Duration timeout = const Duration(seconds: 20)}) async {
    final http.Response r;
    try {
      r = await _http
          .post(Uri.parse('$url/rpc'),
              headers: {'content-type': 'application/json', tokenHeader: code},
              body: jsonEncode({'op': op, ...args}))
          .timeout(timeout);
    } on TimeoutException {
      throw ServerException('The shop server did not answer ($url).');
    } catch (e) {
      throw ServerException('Cannot reach the shop server ($url): $e');
    }
    if (r.statusCode == 401) throw ServerException('The shop server refused this device: wrong code.');
    final body = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    if (body['error'] != null) throw ServerException('${body['error']}');
    return body['result'];
  }

  /// The server's name and version, or throws.
  Future<Map<String, dynamic>> ping() async {
    final r = await _http
        .get(Uri.parse('$url/ping'), headers: {tokenHeader: code}).timeout(const Duration(seconds: 6));
    if (r.statusCode == 401) throw ServerException('wrong code');
    if (r.statusCode != 200) throw ServerException('HTTP ${r.statusCode}');
    final m = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    if (m['app'] != appTag) throw ServerException('not a Quantum Restaurant server');
    return m;
  }

  void close() => _http.close();
}

/// The operations shared by the database and a transaction on the server.
abstract class _RemoteExecutor implements DatabaseExecutor {
  ServerClient get client;
  String? get txn;

  Future<Object?> _call(String op, Map<String, Object?> args) =>
      client.call(op, {if (txn != null) 'txn': txn, ...args});

  List<Map<String, Object?>> _rows(Object? r) => [for (final m in (r as List)) decodeRow(m as Map)];

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async =>
      _call('execute', {'sql': sql, 'args': encodeList(arguments)});

  @override
  Future<int> rawInsert(String sql, [List<Object?>? arguments]) async =>
      (await _call('rawInsert', {'sql': sql, 'args': encodeList(arguments)})) as int;

  @override
  Future<int> insert(String table, Map<String, Object?> values,
          {String? nullColumnHack, ConflictAlgorithm? conflictAlgorithm}) async =>
      (await _call('insert', {'table': table, 'values': encodeRow(values), 'conflict': conflictAlgorithm?.name}))
          as int;

  @override
  Future<List<Map<String, Object?>>> query(String table,
          {bool? distinct,
          List<String>? columns,
          String? where,
          List<Object?>? whereArgs,
          String? groupBy,
          String? having,
          String? orderBy,
          int? limit,
          int? offset}) async =>
      _rows(await _call('query', {
        'table': table,
        'distinct': distinct,
        'columns': columns,
        'where': where,
        'whereArgs': encodeList(whereArgs),
        'groupBy': groupBy,
        'having': having,
        'orderBy': orderBy,
        'limit': limit,
        'offset': offset,
      }));

  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql, [List<Object?>? arguments]) async =>
      _rows(await _call('rawQuery', {'sql': sql, 'args': encodeList(arguments)}));

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) async =>
      (await _call('rawUpdate', {'sql': sql, 'args': encodeList(arguments)})) as int;

  @override
  Future<int> update(String table, Map<String, Object?> values,
          {String? where, List<Object?>? whereArgs, ConflictAlgorithm? conflictAlgorithm}) async =>
      (await _call('update', {
        'table': table,
        'values': encodeRow(values),
        'where': where,
        'whereArgs': encodeList(whereArgs),
        'conflict': conflictAlgorithm?.name,
      })) as int;

  @override
  Future<int> rawDelete(String sql, [List<Object?>? arguments]) async =>
      (await _call('rawDelete', {'sql': sql, 'args': encodeList(arguments)})) as int;

  @override
  Future<int> delete(String table, {String? where, List<Object?>? whereArgs}) async =>
      (await _call('delete', {'table': table, 'where': where, 'whereArgs': encodeList(whereArgs)})) as int;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName} is not available on the shop server');
}

/// The shop's database on the server PC, used like a local one.
class RemoteDatabase extends _RemoteExecutor implements Database {
  RemoteDatabase(String url, String code) : client = ServerClient(url, code);

  @override
  final ServerClient client;
  @override
  String? get txn => null;

  @override
  String get path => client.url;

  @override
  bool get isOpen => true;

  @override
  Database get database => this;

  @override
  Future<void> close() async => client.close();

  /// Runs [action] in one transaction on the server; other devices wait
  /// until it commits. An error rolls it back.
  @override
  Future<T> transaction<T>(Future<T> Function(Transaction txn) action, {bool? exclusive}) async {
    final id = (await client.call('begin', {})) as String;
    final t = _RemoteTransaction(client, id, this);
    try {
      final r = await action(t);
      await client.call('commit', {'txn': id});
      return r;
    } catch (_) {
      try {
        await client.call('rollback', {'txn': id});
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<T> readTransaction<T>(Future<T> Function(Transaction txn) action) => transaction(action);
}

class _RemoteTransaction extends _RemoteExecutor implements Transaction {
  _RemoteTransaction(this.client, this.txn, this.database);
  @override
  final ServerClient client;
  @override
  final String txn;
  @override
  final Database database;
}

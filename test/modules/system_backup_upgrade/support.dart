import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';

typedef Handler = Object? Function(String name, Json params);

class Call {
  const Call(this.name, this.params, this.timeout);

  final String name;
  final Json params;
  final Duration? timeout;

  String? get command => params['command'] as String?;
  List<Object?> get args => (params['params'] as List?) ?? const [];
  String get script => args.length > 1 ? '${args[1]}' : '';
}

Json execOk([String stdout = '', String stderr = '']) => {
  'code': 0,
  'stdout': stdout,
  'stderr': stderr,
};

Json execFail([int code = 1]) => {'code': code, 'stdout': '', 'stderr': ''};

class FakeUbus implements Ubus {
  FakeUbus([this.handler]);

  Handler? handler;
  final List<Call> log = [];

  List<Call> get execs => [
    for (final c in log)
      if (c.name == 'file.exec') c,
  ];

  List<String> get names => [for (final c in log) c.name];

  @override
  Future<Json> call(
    String object,
    String method,
    Json params, {
    Duration? timeout,
  }) async {
    final name = '$object.$method';
    log.add(Call(name, params, timeout));
    var reply = handler?.call(name, params);
    if (reply is Future) reply = await reply;
    if (reply is CoreError) throw reply;
    if (reply is Json) return reply;
    if (name == 'file.exec') return execFail();
    throw CoreError.notFound();
  }

  @override
  Future<Json> list(String object) async => {};
}

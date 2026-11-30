import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';

const Set<String> diagTools = <String>{
  'ping',
  'ping6',
  'traceroute',
  'nslookup',
};

final RegExp _hostPattern = RegExp(r'^[A-Za-z0-9.:-]{1,253}$');

void validateDiag(String tool, String host, int? count) {
  if (!diagTools.contains(tool)) throw badParam('tool is not allowed');
  if (!_hostPattern.hasMatch(host) || host.startsWith('-')) {
    throw badParam('host has characters that are not allowed');
  }
  if (count != null && (count < 1 || count > 10)) {
    throw badParam('count must be 1 to 10');
  }
}

Future<Json> buildDiag(Rpc rpc, String tool, String host, int? count) async {
  const timeout = Duration(seconds: 25);
  final n = '${count ?? 4}';
  late final String command;
  late final List<String> args;
  switch (tool) {
    case 'ping':
      command = '/bin/ping';
      args = ['-c', n, '-W', '2', host];
    case 'ping6':
      if (await rpc.exists('/bin/ping6')) {
        command = '/bin/ping6';
        args = ['-c', n, '-W', '2', host];
      } else {
        command = '/bin/ping';
        args = ['-6', '-c', n, '-W', '2', host];
      }
    case 'traceroute':
      command = await rpc.exists('/usr/bin/traceroute')
          ? '/usr/bin/traceroute'
          : '/bin/traceroute';
      args = ['-q', '1', '-w', '1', '-m', '15', host];
    default:
      command = '/usr/bin/nslookup';
      args = [host];
  }
  final reply = await rpc.execRaw(command, args, timeout: timeout);
  var output =
      '${readString(reply['stdout']) ?? ''}${readString(reply['stderr']) ?? ''}';
  if (output.length > 16384) output = output.substring(0, 16384);
  return <String, Object?>{
    'output': output,
    'code': readInt(reply['code']) ?? 0,
  };
}

import 'package:keystone/core/model/module.dart';

Map<String, Object?> sec(
  String type,
  String name,
  int index, [
  Map<String, Object?> options = const {},
]) => {'.type': type, '.name': name, '.index': index, ...options};

ModuleData moduleOf(
  Map<String, Map<String, Object?>> sections, {
  String backend = 'fw4',
  bool withConfig = true,
}) => ModuleData.fromJson({
  'id': 'firewall',
  'configs': withConfig ? {'firewall': sections} : {},
  'status': {'backend': backend},
});

Map<String, Map<String, Object?>> sample() => {
  'cfg01': sec('defaults', 'cfg01', 0, {
    'input': 'ACCEPT',
    'output': 'ACCEPT',
    'forward': 'REJECT',
    'synflood_protect': '1',
  }),
  'lan': sec('zone', 'lan', 1, {
    'name': 'lan',
    'input': 'ACCEPT',
    'output': 'ACCEPT',
    'forward': 'ACCEPT',
    'network': ['lan'],
  }),
  'wan': sec('zone', 'wan', 2, {
    'name': 'wan',
    'input': 'REJECT',
    'output': 'ACCEPT',
    'forward': 'REJECT',
    'masq': '1',
    'network': ['wan', 'wan6'],
  }),
  'f1': sec('forwarding', 'f1', 3, {'src': 'lan', 'dest': 'wan'}),
  'r1': sec('redirect', 'r1', 4, {
    'name': 'SSH Forward',
    'src': 'wan',
    'src_dport': '2222',
    'dest': 'lan',
    'dest_ip': '192.168.1.50',
    'dest_port': '22',
    'proto': 'tcp',
    'target': 'DNAT',
  }),
  'u1': sec('rule', 'u1', 5, {
    'name': 'Allow-DHCP-Renew',
    'src': 'wan',
    'dest': 'lan',
    'proto': 'udp',
    'dest_port': '68',
    'target': 'ACCEPT',
  }),
  'u2': sec('rule', 'u2', 6, {
    'name': 'Block cam',
    'src': 'lan',
    'src_mac': 'aa-bb-cc-dd-ee-ff',
    'target': 'DROP',
  }),
};

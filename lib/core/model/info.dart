import 'package:keystone/core/model/common.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';

class ModemRef {
  const ModemRef({required this.id, required this.label, required this.raw});

  factory ModemRef.fromJson(Map<String, Object?> json) {
    return ModemRef(
      id: readString(json['id']),
      label: readString(json['label']),
      raw: json,
    );
  }

  final String? id;
  final String? label;
  final Map<String, Object?> raw;
}

class Info {
  const Info({
    required this.api,
    required this.methods,
    required this.release,
    required this.board,
    required this.pkg,
    required this.firewall,
    required this.modem,
    required this.modems,
    required this.ubus,
    required this.configs,
    required this.bins,
    required this.subscribe,
    required this.raw,
  });

  factory Info.fromJson(Map<String, Object?> json) {
    final releaseMap = readMap(json['release']);
    final boardMap = readMap(json['board']);
    return Info(
      api: readInts(json['api']),
      methods: readStrings(json['methods']),
      release: releaseMap == null ? null : Release.fromJson(releaseMap),
      board: boardMap == null ? null : Board.fromJson(boardMap),
      pkg: PkgEngine.from(json['pkg']),
      firewall: FirewallKind.from(json['firewall']),
      modem: ModemSource.from(json['modem']),
      modems: readList(json['modems'], ModemRef.fromJson),
      ubus: readStrings(json['ubus']),
      configs: readStrings(json['configs']),
      bins: readStrings(json['bins']),
      subscribe: readBool(json['subscribe']),
      raw: json,
    );
  }

  final List<int> api;
  final List<String> methods;
  final Release? release;
  final Board? board;
  final PkgEngine pkg;
  final FirewallKind firewall;
  final ModemSource modem;
  final List<ModemRef> modems;
  final List<String> ubus;
  final List<String> configs;
  final List<String> bins;
  final bool? subscribe;
  final Map<String, Object?> raw;
}

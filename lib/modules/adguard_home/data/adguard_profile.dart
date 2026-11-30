// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/read.dart';

enum AghServerKind {
  onRouter('localRouter'),
  remote('externalHost');

  const AghServerKind(this.stored);

  final String stored;

  static AghServerKind parse(Object? value) =>
      value == onRouter.stored ? onRouter : remote;
}

class AghServer {
  const AghServer({
    required this.id,
    required this.label,
    required this.kind,
    required this.address,
    this.port = 3000,
    this.secure = false,
    this.routerId,
  });

  AghServer.onRouter({required String routerId, required String address})
    : this(
        id: 'local_$routerId',
        label: 'Router ($address)',
        kind: AghServerKind.onRouter,
        address: address,
        routerId: routerId,
      );

  AghServer.remote({
    required String label,
    required String address,
    int port = 3000,
    bool secure = false,
    String? id,
  }) : this(
         id: id ?? 'ext_${DateTime.now().millisecondsSinceEpoch}',
         label: label,
         kind: AghServerKind.remote,
         address: address,
         port: port,
         secure: secure,
       );

  AghServer.fromJson(Map<String, Object?> json)
    : this(
        id: readString(json['id']) ?? '',
        label: readString(json['name']) ?? '',
        kind: AghServerKind.parse(json['type']),
        address: readString(json['host']) ?? '',
        port: readInt(json['port']) ?? 3000,
        secure: readBool(json['use_https']) ?? false,
        routerId: readString(json['router_id']),
      );

  final String id;
  final String label;
  final AghServerKind kind;
  final String address;
  final int port;
  final bool secure;
  final String? routerId;

  bool get onThisRouter => kind == AghServerKind.onRouter;

  AghServer withChanges({
    String? routerId,
    String? label,
    String? address,
    int? port,
    bool? secure,
  }) => AghServer(
    id: id,
    label: label ?? this.label,
    kind: kind,
    address: address ?? this.address,
    port: port ?? this.port,
    secure: secure ?? this.secure,
    routerId: routerId ?? this.routerId,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': label,
    'type': kind.stored,
    'host': address,
    'port': port,
    'use_https': secure,
    if (onThisRouter) 'router_id': routerId,
  };

  @override
  bool operator ==(Object other) =>
      other is AghServer &&
      (other.id, other.label, other.kind, other.address) ==
          (id, label, kind, address) &&
      (other.port, other.secure, other.routerId) == (port, secure, routerId);

  @override
  int get hashCode =>
      Object.hash(id, label, kind, address, port, secure, routerId);
}

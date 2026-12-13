part of 'app.dart';

extension _PeerPermissions on _GullixShellState {
  Widget peerPermissionButton(String key, String name) => IconButton(
    tooltip: c.tr('设备权限', 'Device permissions'),
    onPressed: c.connected && !c.busy
        ? () => managePeerPermissions(key, name)
        : null,
    icon: const Icon(Icons.admin_panel_settings_outlined, size: 19),
  );

  String _capabilityLabel(String capability) => switch (capability) {
    'forward.listen' => c.tr('在本机监听', 'Listen on this device'),
    'forward.dial' => c.tr('连接本机侧的目标', 'Connect to a target from this device'),
    _ => capability,
  };

  Future<void> managePeerPermissions(String key, String name) async {
    var permissions = c.gateway.peerPermissions(key);
    var saving = false;
    String? saveError;
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) {
          Future<void> save(
            PeerPermission permission, {
            bool remove = false,
          }) async {
            if (saving) return;
            update(() {
              saving = true;
              saveError = null;
            });
            final failure = await c.run(
              () =>
                  c.gateway.setPeerPermission(key, permission, remove: remove),
              success: remove
                  ? c.tr('已撤销设备权限', 'Device permission revoked')
                  : c.tr('已授予设备权限', 'Device permission granted'),
            );
            if (!context.mounted) return;
            update(() {
              saving = false;
              saveError = failure;
              if (failure == null) permissions = c.gateway.peerPermissions(key);
            });
          }

          return AlertDialog(
            scrollable: true,
            title: Text(c.tr('设备权限', 'Device permissions')),
            content: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name.isEmpty ? shortKey(key) : '$name · ${shortKey(key)}',
                  ),
                  const SizedBox(height: 12),
                  FutureBuilder<List<PeerPermission>>(
                    future: permissions,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const LinearProgressIndicator();
                      }
                      if (snapshot.hasError) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(c.localizedError(snapshot.error!)),
                            TextButton(
                              onPressed: () => update(() {
                                saveError = null;
                                permissions = c.gateway.peerPermissions(key);
                              }),
                              child: Text(c.tr('重试', 'Retry')),
                            ),
                          ],
                        );
                      }
                      final grants = snapshot.requireData;
                      final forwarded = grants.where(
                        (p) =>
                            p != tunPeerPermission &&
                            p != publishedForwardPeerPermission,
                      );
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              c.tr('允许 TUN 组网', 'Allow TUN networking'),
                            ),
                            subtitle: Text(
                              c.tr(
                                '两端都需要开启 TUN 并授予对方组网权限。',
                                'Enable TUN and grant each device permission on both ends.',
                              ),
                            ),
                            value: grants.contains(tunPeerPermission),
                            onChanged: saving
                                ? null
                                : (value) =>
                                      save(tunPeerPermission, remove: !value),
                          ),
                          if (c.gateway.accountPeers.containsKey(key))
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                c.tr(
                                  '允许已发布服务转发',
                                  'Allow forwarding for published services',
                                ),
                              ),
                              subtitle: Text(
                                c.tr(
                                  '同账号设备默认允许。可访问已发布的服务，并在本机发起访问时建立映射。',
                                  'Allowed by default for same-account devices. Covers published services and mappings requested on this device.',
                                ),
                              ),
                              value: grants.contains(
                                publishedForwardPeerPermission,
                              ),
                              onChanged: saving
                                  ? null
                                  : (value) => save(
                                      publishedForwardPeerPermission,
                                      remove: !value,
                                    ),
                            ),
                          const Divider(),
                          Text(c.tr('转发权限', 'Forwarding permissions')),
                          if (forwarded.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                c.tr(
                                  '尚未授予转发权限',
                                  'No forwarding permissions granted',
                                ),
                              ),
                            ),
                          for (final rule in forwarded)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(_capabilityLabel(rule.capability)),
                              subtitle: Text(
                                '${rule.network} · ${rule.protocol.toUpperCase()} · '
                                '${rule.portStart == rule.portEnd ? rule.portStart : '${rule.portStart}–${rule.portEnd}'}',
                              ),
                              trailing: IconButton(
                                tooltip: c.tr(
                                  '撤销转发权限',
                                  'Revoke forwarding permission',
                                ),
                                onPressed: saving
                                    ? null
                                    : () => save(rule, remove: true),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ),
                          TextButton.icon(
                            onPressed: saving
                                ? null
                                : () async {
                                    final rule = await _forwardPermissionForm(
                                      context,
                                    );
                                    if (rule != null && context.mounted) {
                                      await save(rule);
                                    }
                                  },
                            icon: const Icon(Icons.add),
                            label: Text(
                              c.tr('添加转发权限', 'Add forwarding permission'),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  if (saving) const LinearProgressIndicator(),
                  if (saveError case final error?)
                    Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(c.tr('关闭', 'Close')),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<PeerPermission?> _forwardPermissionForm(BuildContext context) {
    final form = GlobalKey<FormState>();
    String? capability;
    var protocol = 'tcp', network = '', ports = '';
    return showDialog<PeerPermission>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(c.tr('添加转发权限', 'Add forwarding permission')),
        content: SizedBox(
          width: 420,
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: c.tr('转发类型', 'Forwarding type'),
                  ),
                  items: [
                    for (final type in ['forward.listen', 'forward.dial'])
                      DropdownMenuItem(
                        value: type,
                        child: Text(_capabilityLabel(type)),
                      ),
                  ],
                  onChanged: (value) => capability = value,
                  validator: (value) => value == null
                      ? c.tr('请选择转发类型', 'Select a forwarding type')
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  decoration: InputDecoration(
                    labelText: c.tr(
                      '地址范围（IP 或 CIDR）',
                      'Address scope (IP or CIDR)',
                    ),
                    hintText: '127.0.0.1',
                  ),
                  onChanged: (value) => network = value.trim(),
                  validator: (_) {
                    if (network.isNotEmpty &&
                        (kIsWeb || _validPermissionNetwork(network))) {
                      return null;
                    }
                    return c.tr('请输入有效的 IP 或 CIDR', 'Enter a valid IP or CIDR');
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: protocol,
                  decoration: InputDecoration(
                    labelText: c.tr('协议', 'Protocol'),
                  ),
                  items: [
                    for (final value in ['tcp', 'udp', 'any'])
                      DropdownMenuItem(
                        value: value,
                        child: Text(
                          value == 'any'
                              ? c.tr('TCP 和 UDP', 'TCP and UDP')
                              : value.toUpperCase(),
                        ),
                      ),
                  ],
                  onChanged: (value) => protocol = value!,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  decoration: InputDecoration(
                    labelText: c.tr('端口或端口范围', 'Port or port range'),
                    hintText: '8000-8100',
                  ),
                  onChanged: (value) => ports = value.trim(),
                  validator: (_) => _permissionPorts(ports) == null
                      ? c.tr(
                          '请输入 1–65535 内的端口或范围',
                          'Enter a port or range within 1–65535',
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(c.tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              final (start, end) = _permissionPorts(ports)!;
              Navigator.pop(dialog, (
                capability: capability!,
                network: network,
                protocol: protocol,
                portStart: start,
                portEnd: end,
              ));
            },
            child: Text(c.tr('授权', 'Grant')),
          ),
        ],
      ),
    );
  }
}

bool _validPermissionNetwork(String network) {
  final parts = network.split('/');
  final ip = InternetAddress.tryParse(parts.first);
  if (ip == null || parts.length > 2) return false;
  if (parts.length == 1) return true;
  final prefixLength = int.tryParse(parts.last);
  return prefixLength != null &&
      prefixLength >= 0 &&
      prefixLength <= ip.rawAddress.length * 8;
}

(int, int)? _permissionPorts(String ports) {
  final parts = RegExp(r'^(\d+)(?:-(\d+))?$').firstMatch(ports);
  if (parts == null) return null;
  final start = int.tryParse(parts[1]!);
  final end = int.tryParse(parts[2] ?? parts[1]!);
  if (start == null || end == null || start < 1 || end < start || end > 65535) {
    return null;
  }
  return (start, end);
}

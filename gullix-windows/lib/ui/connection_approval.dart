part of 'app.dart';

extension _ConnectionApproval on _GullixShellState {
  Future<void> showConnectionRequest(ConnectionRequest request) async {
    final controller = c;
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<ConnectionChoice>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) => PopScope(
        canPop: false,
        child: AlertDialog(
          scrollable: true,
          icon: const Icon(Icons.devices_other_outlined, size: 28),
          title: Text(c.tr('新的连接请求', 'Connection request')),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.tr(
                    '以下设备请求与你连接。请核对公钥。',
                    'This device wants to connect. Verify its public key before accepting.',
                  ),
                ),
                const SizedBox(height: 16),
                detailLine(c.tr('设备名称', 'Device name'), request.name),
                detailLine(c.tr('来源地址', 'Source address'), request.address),
                const SizedBox(height: 8),
                Text(c.tr('设备公钥', 'Device public key')),
                SelectableText(
                  request.publicKey,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => navigator.pop(ConnectionChoice.block),
              child: Text(c.tr('拉黑', 'Block')),
            ),
            TextButton(
              onPressed: () => navigator.pop(ConnectionChoice.pause),
              child: Text(c.tr('拒绝 5 分钟', 'Decline for 5 min')),
            ),
            TextButton(
              onPressed: () => navigator.pop(ConnectionChoice.decline),
              child: Text(c.tr('拒绝', 'Decline')),
            ),
            OutlinedButton(
              onPressed: () => navigator.pop(ConnectionChoice.trust),
              child: Text(c.tr('接受并信任', 'Accept and trust')),
            ),
            FilledButton(
              onPressed: () => navigator.pop(ConnectionChoice.accept),
              child: Text(c.tr('接受一次', 'Accept once')),
            ),
          ],
        ),
      ),
    );
    void closeExpiredRequest() {
      if (!controller.hasConnectionRequest(request.id) && route.isActive) {
        navigator.removeRoute(route);
      }
    }

    controller.addListener(closeExpiredRequest);
    ConnectionChoice? choice;
    try {
      choice = await navigator.push(route);
    } finally {
      controller.removeListener(closeExpiredRequest);
    }
    if (!mounted || choice == null) return;
    try {
      await controller.respondToConnection(request, choice);
    } catch (error) {
      toast(AppController.readableError(error), error: true);
    }
  }

  Future<void> manageBlacklist() async {
    Map<String, String> peers;
    try {
      peers = await c.gateway.blacklist();
    } catch (error) {
      toast(AppController.readableError(error), error: true);
      return;
    }
    if (!mounted) return;
    var saving = false;
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, change) {
          Future<void> save(String key, {bool remove = false}) async {
            change(() => saving = true);
            try {
              await c.gateway.setPeerBlock(key, '', remove: remove);
              final updated = await c.gateway.blacklist();
              if (context.mounted) change(() => peers = updated);
              unawaited(c.refresh());
            } catch (error) {
              toast(AppController.readableError(error), error: true);
            } finally {
              if (context.mounted) change(() => saving = false);
            }
          }

          return AlertDialog(
            title: Text(c.tr('黑名单', 'Blacklist')),
            content: SizedBox(
              width: 500,
              height: peers.isEmpty ? null : 300,
              child: peers.isEmpty
                  ? Text(c.tr('当前没有拉黑的设备。', 'No blocked devices.'))
                  : ListView(
                      children: [
                        for (final peer in peers.entries)
                          peerKeyTile(
                            peer,
                            actions: [
                              TextButton(
                                onPressed: saving
                                    ? null
                                    : () => save(peer.key, remove: true),
                                child: Text(c.tr('解除拉黑', 'Unblock')),
                              ),
                            ],
                          ),
                      ],
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(c.tr('关闭', 'Close')),
              ),
              FilledButton.icon(
                onPressed: saving
                    ? null
                    : () async {
                        final key = await inputDialog(
                          c.tr('拉黑设备', 'Block device'),
                          c.tr('设备公钥', 'Device public key'),
                          '',
                          validate: (value) =>
                              RegExp(
                                r'^[0-9a-fA-F]{64}$',
                              ).hasMatch(value.trim())
                              ? null
                              : c.tr(
                                  '请输入 64 位十六进制设备公钥',
                                  'Enter a 64-character hexadecimal device public key',
                                ),
                        );
                        if (key != null && context.mounted) {
                          await save(key.trim());
                        }
                      },
                icon: const Icon(Icons.block, size: 17),
                label: Text(c.tr('拉黑设备', 'Block device')),
              ),
            ],
          );
        },
      ),
    );
  }

  String formatPeerBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GiB';
  }
}

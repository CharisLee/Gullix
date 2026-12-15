part of 'app.dart';

extension _Pages on _GullixShellState {
  String overviewCardTitle(String id) => switch (id) {
    'core' => c.tr('本地核心', 'Local core'),
    'summary' => c.tr('网络概况', 'Network summary'),
    'history' => c.tr('连接历史', 'Connection history'),
    'devices' => c.tr('我的设备', 'My devices'),
    'traffic' => c.tr('实时流量', 'Live traffic'),
    'services' => c.tr('快捷访问', 'Quick access'),
    _ => c.tr('最近活动', 'Recent activity'),
  };

  Future<void> customizeOverview() async {
    final order = c.overviewOrder.toList();
    final sizes = {for (final id in order) id: c.overviewSize(id)};
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, change) => AlertDialog(
          title: Text(c.tr('调整总览卡片', 'Arrange overview cards')),
          content: SizedBox(
            width: 540,
            height: 465,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.tr(
                    '拖动排序。每张卡片可单独设置宽度和比例，窄窗口下自动铺满。',
                    'Drag to reorder. Choose each card’s width and aspect ratio. Cards fill narrow windows.',
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ReorderableListView.builder(
                    itemCount: order.length,
                    buildDefaultDragHandles: false,
                    onReorderItem: (from, to) => change(() {
                      order.insert(to, order.removeAt(from));
                    }),
                    itemBuilder: (context, index) {
                      final id = order[index];
                      final size =
                          sizes[id] ?? AppController.defaultOverviewSize;
                      return ListTile(
                        key: ValueKey(id),
                        title: Text(overviewCardTitle(id)),
                        contentPadding: EdgeInsets.zero,
                        subtitle: Wrap(
                          spacing: 12,
                          children: [
                            DropdownButton<OverviewWidth>(
                              key: ValueKey('overview-width-$id'),
                              value: size.width,
                              items: [
                                DropdownMenuItem(
                                  value: OverviewWidth.half,
                                  child: Text(c.tr('半宽', 'Half width')),
                                ),
                                DropdownMenuItem(
                                  value: OverviewWidth.wide,
                                  child: Text(
                                    c.tr('四分之三宽', 'Three-quarter width'),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: OverviewWidth.full,
                                  child: Text(c.tr('全宽', 'Full width')),
                                ),
                              ],
                              onChanged: (value) => change(() {
                                if (value != null) {
                                  sizes[id] = (width: value, ratio: size.ratio);
                                }
                              }),
                            ),
                            DropdownButton<OverviewRatio>(
                              key: ValueKey('overview-ratio-$id'),
                              value: size.ratio,
                              items: [
                                DropdownMenuItem(
                                  value: OverviewRatio.automatic,
                                  child: Text(c.tr('自动高度', 'Auto height')),
                                ),
                                const DropdownMenuItem(
                                  value: OverviewRatio.panoramic,
                                  child: Text('2:1'),
                                ),
                                const DropdownMenuItem(
                                  value: OverviewRatio.landscape,
                                  child: Text('3:2'),
                                ),
                                const DropdownMenuItem(
                                  value: OverviewRatio.square,
                                  child: Text('1:1'),
                                ),
                                const DropdownMenuItem(
                                  value: OverviewRatio.portrait,
                                  child: Text('4:5'),
                                ),
                              ],
                              onChanged: (value) => change(() {
                                if (value != null) {
                                  sizes[id] = (width: size.width, ratio: value);
                                }
                              }),
                            ),
                          ],
                        ),
                        trailing: ReorderableDragStartListener(
                          index: index,
                          child: Tooltip(
                            message: c.tr('拖动排序', 'Drag to reorder'),
                            child: const Padding(
                              padding: EdgeInsets.all(10),
                              child: Icon(Icons.drag_handle_rounded),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => change(() {
                order
                  ..clear()
                  ..addAll(AppController.overviewCards);
                sizes.clear();
              }),
              child: Text(c.tr('恢复默认', 'Reset')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(c.tr('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(c.tr('保存', 'Save')),
            ),
          ],
        ),
      ),
    );
    if (saved == true && mounted) await c.setOverviewLayout(order, sizes);
  }

  Widget overview() => LayoutBuilder(
    builder: (context, constraints) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: customizeOverview,
              icon: const Icon(Icons.dashboard_customize_outlined, size: 18),
              label: Text(c.tr('调整卡片', 'Arrange cards')),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 18,
            runSpacing: 18,
            children: [
              for (final id in c.overviewOrder)
                sizedOverviewCard(id, constraints.maxWidth),
            ],
          ),
        ],
      );
    },
  );

  Widget sizedOverviewCard(String id, double available) {
    final size = c.overviewSize(id);
    final width = available >= 900
        ? (available + 18) * size.width.fraction - 18
        : available;
    final ratio = size.ratio.ratio;
    final card = overviewCard(id);
    return SizedBox(
      key: ValueKey(id),
      width: width,
      height: ratio == null ? null : width / ratio,
      child: ratio == null
          ? card
          : ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SingleChildScrollView(
                primary: false,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: width / ratio),
                  child: card,
                ),
              ),
            ),
    );
  }

  Widget overviewCard(String id) => switch (id) {
    'core' => localCoreCard(),
    'summary' => networkSummaryCard(),
    'history' => connectionHistoryCard(),
    'devices' => overviewDevicesCard(),
    'traffic' => trafficCard(),
    'services' => overviewServicesCard(),
    _ => overviewActivityCard(),
  };

  Widget localCoreCard() => Container(
    padding: const EdgeInsets.all(25),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: dark
            ? [const Color(0xFF202F4A), const Color(0xFF1E2635)]
            : [const Color(0xFFEAF2FF), const Color(0xFFF2F7FF)],
      ),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(
        color: dark ? const Color(0xFF2D405E) : const Color(0xFFDFEAFD),
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 45,
              height: 45,
              decoration: BoxDecoration(
                color: blue.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(Icons.shield_outlined, color: blue, size: 26),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.connected
                        ? c.tr('你的连接，已就绪', 'Ready to connect')
                        : c.tr('让连接，从这里开始', 'Connect your first device'),
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    c.connected
                        ? (c.gateway.demo
                              ? c.tr('连接场景预览 · 当前为示例数据', 'Demo connections')
                              : c.tr(
                                  '核心正在本机运行 · 由你掌握连接',
                                  'Core is running locally',
                                ))
                        : c.tr(
                            '启动本地核心，安全连接你的设备',
                            'Start the core to connect your devices securely',
                          ),
                    style: const TextStyle(fontSize: 11),
                  ),
                ],
              ),
            ),
            statusPill(
              c.connected ? c.tr('运行中', 'Running') : c.tr('未启动', 'Stopped'),
              c.connected ? green : const Color(0xFF8B98AE),
            ),
          ],
        ),
        const SizedBox(height: 25),
        Row(
          children: [
            const Icon(Icons.computer_rounded, size: 17, color: blue),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                c.snapshot.name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ink,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: c.snapshot.publicKey.isEmpty
                  ? null
                  : () => copy(
                      c.snapshot.publicKey,
                      c.tr('设备公钥', 'Device public key'),
                    ),
              icon: const Icon(Icons.copy, size: 13),
              label: Text(
                c.tr('复制公钥', 'Copy public key'),
                style: TextStyle(fontSize: 11),
              ),
            ),
            const SizedBox(width: 7),
            OutlinedButton(
              onPressed: c.busy
                  ? null
                  : () => c.connected || backgroundCore
                        ? confirmStop()
                        : perform(
                            c.gateway.start,
                            success: c.tr('核心已启动', 'Core started'),
                          ),
              child: Text(
                c.connected || backgroundCore
                    ? c.tr('停止核心', 'Stop core')
                    : c.tr('启动核心', 'Start core'),
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget networkSummaryCard() {
    final online = c.snapshot.devices.where((device) => device.online).length;
    return panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          sectionTitle(c.tr('网络概况', 'Network summary')),
          const SizedBox(height: 21),
          Row(
            children: [
              Expanded(
                child: metric(
                  '$online',
                  c.tr('在线设备', 'Online devices'),
                  Icons.devices_rounded,
                  blue,
                ),
              ),
              Container(
                height: 45,
                width: 1,
                color: Theme.of(context).dividerColor,
              ),
              const SizedBox(width: 23),
              Expanded(
                child: metric(
                  '${c.snapshot.active.length}',
                  c.tr('活跃服务', 'Active services'),
                  Icons.swap_horiz_rounded,
                  green,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            c.tr(
              '共 ${c.snapshot.devices.length} 台设备 · ${c.snapshot.published.length} 项本地发布',
              '${c.snapshot.devices.length} devices · ${c.snapshot.published.length} local services',
            ),
            style: const TextStyle(fontSize: 11, color: Color(0xFF96A0B2)),
          ),
        ],
      ),
    );
  }

  Widget overviewDevicesCard() {
    final devices = orderedDevices();
    return panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          sectionTitle(
            c.tr('我的设备', 'My devices'),
            action: c.tr('查看全部  →', 'View all →'),
            onTap: () => navigate(1),
          ),
          const SizedBox(height: 6),
          if (devices.isEmpty)
            empty(
              c.tr('还没有连接设备', 'No connected devices'),
              c.tr(
                '添加另一台电脑或硬件节点，开始第一次连接。',
                'Add a computer or another node to start connecting.',
              ),
              Icons.devices_other_rounded,
              action: c.tr('添加设备', 'Add device'),
              onTap: c.connected ? addDevice : null,
            ),
          for (final d in devices.take(3)) deviceRow(d),
          if (devices.isNotEmpty) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: c.connected ? addDevice : null,
                icon: const Icon(Icons.add, size: 16),
                label: Text(c.tr('连接另一台设备', 'Connect a device')),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget overviewServicesCard() => panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        sectionTitle(
          c.tr('快捷访问', 'Quick access'),
          action: c.tr('管理服务  →', 'Manage services →'),
          onTap: () {
            update(() => serviceTab = 0);
            navigate(2);
          },
        ),
        const SizedBox(height: 9),
        if (c.snapshot.active.isEmpty)
          empty(
            c.tr('常用服务会出现在这里', 'Your services appear here'),
            c.tr(
              '连接设备后，选择它发布的服务并映射到本机端口。',
              'Select a published service from a connected device and map it to a local port.',
            ),
            Icons.grid_view_outlined,
          ),
        if (c.snapshot.active.isNotEmpty)
          Wrap(
            spacing: 14,
            runSpacing: 12,
            children: [
              for (final s in c.snapshot.active.take(4))
                SizedBox(width: 265, child: serviceQuickCard(s)),
              SizedBox(
                width: 200,
                child: OutlinedButton.icon(
                  onPressed: c.connected ? accessService : null,
                  icon: const Icon(Icons.add_link, size: 20),
                  label: Text(c.tr('访问远端服务', 'Access remote service')),
                ),
              ),
            ],
          ),
      ],
    ),
  );

  Widget overviewActivityCard() => panel(
    child: Column(
      children: [
        sectionTitle(
          c.tr('最近活动', 'Recent activity'),
          action: c.tr('查看记录  →', 'View log →'),
          onTap: showActivity,
        ),
        const SizedBox(height: 8),
        if (c.activities.isEmpty)
          Padding(
            padding: EdgeInsets.all(15),
            child: Text(
              c.tr(
                '连接事件和操作结果会显示在这里',
                'Connection events and results appear here',
              ),
            ),
          ),
        for (final a in c.activities.take(3)) activityRow(a),
      ],
    ),
  );

  Widget metric(String value, String title, IconData icon, Color color) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                value,
                style: TextStyle(
                  fontSize: 30,
                  color: ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Icon(icon, size: 20, color: color),
            ],
          ),
          const SizedBox(height: 5),
          Text(title, style: const TextStyle(fontSize: 11)),
        ],
      );
  Widget trafficCard() => panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        sectionTitle(c.tr('实时流量', 'Live traffic')),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.tr('↓  接收', '↓  Download'),
                    style: TextStyle(color: blue, fontSize: 11),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    formatRate(c.down),
                    style: TextStyle(
                      color: ink,
                      fontWeight: FontWeight.w700,
                      fontSize: 21,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.tr('↑  发送', '↑  Upload'),
                    style: TextStyle(color: green, fontSize: 11),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    formatRate(c.up),
                    style: TextStyle(
                      color: ink,
                      fontWeight: FontWeight.w700,
                      fontSize: 21,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 98,
          width: double.infinity,
          child: CustomPaint(painter: TrafficPainter(c.history, dark)),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              c.tr('45 秒前', '45 seconds ago'),
              style: TextStyle(fontSize: 10, color: Color(0xFF9AA5B7)),
            ),
            Text(
              c.tr('现在', 'Now'),
              style: TextStyle(fontSize: 10, color: Color(0xFF9AA5B7)),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          c.gateway.demo
              ? c.tr('示例曲线 · 每秒刷新', 'Simulated traffic · Updates every second')
              : c.tr(
                  '核心 UDP 收发速率，含协议开销',
                  'Core UDP throughput, including protocol overhead',
                ),
          style: const TextStyle(fontSize: 10, color: Color(0xFF96A2B5)),
        ),
      ],
    ),
  );
  List<Device> orderedDevices() {
    final accountPeers = Map.of(c.gateway.accountPeers)
      ..remove(c.snapshot.publicKey);
    final list = [
      for (final d in c.snapshot.devices)
        if (accountPeers.remove(d.key) case final name?)
          d.withAccountName(name)
        else
          d,
      for (final peer in accountPeers.entries)
        Device(
          name: peer.value,
          key: peer.key,
          address: '',
          status: 'unconnected',
          accountPeer: true,
        ),
    ];
    list.sort((a, b) {
      final fa = c.favorites.contains(a.key), fb = c.favorites.contains(b.key);
      if (fa != fb) return fa ? -1 : 1;
      if (a.accountPeer != b.accountPeer) return a.accountPeer ? -1 : 1;
      return a.name.compareTo(b.name);
    });
    return list;
  }

  String deviceStatus(Device device) => device.online
      ? c.tr('已连接', 'Connected')
      : device.status == 'unconnected'
      ? c.tr('未连接', 'Not connected')
      : c.tr('离线', 'Offline');

  Widget accountPeerBadge() =>
      statusPill(c.tr('同账号 · 自动白名单', 'Same account · Trusted'), blue);

  IconData deviceIcon(String name) => name.toLowerCase().contains('nas')
      ? Icons.dns_outlined
      : name.contains(c.tr('节点', 'Node'))
      ? Icons.router_outlined
      : Icons.desktop_windows_outlined;
  Widget deviceRow(Device d) => InkWell(
    borderRadius: BorderRadius.circular(11),
    onTap: () => deviceDetails(d),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: [
          Container(
            width: 43,
            height: 43,
            decoration: BoxDecoration(
              color: dark ? const Color(0xFF293342) : const Color(0xFFF2F5FA),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              deviceIcon(d.name),
              color: const Color(0xFF7D91B5),
              size: 23,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  d.name,
                  style: TextStyle(
                    color: ink,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  d.accountPeer
                      ? c.tr('同账号 · 自动白名单', 'Same account · Trusted')
                      : d.online
                      ? '${d.services} 项活跃转发 · 点击查看详情'
                      : c.tr('设备暂时离线', 'Device offline'),
                  style: const TextStyle(
                    fontSize: 10,
                    color: Color(0xFF94A0B3),
                  ),
                ),
              ],
            ),
          ),
          statusPill(
            deviceStatus(d),
            d.online ? green : const Color(0xFF99A3B5),
          ),
          const SizedBox(width: 6),
          const Icon(Icons.chevron_right, size: 17, color: Color(0xFFA4ADBC)),
        ],
      ),
    ),
  );
  Widget serviceQuickCard(ActiveService s) => InkWell(
    onTap: () => serviceDetails(s),
    borderRadius: BorderRadius.circular(12),
    child: Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            width: 37,
            height: 37,
            decoration: BoxDecoration(
              color: blue.withValues(alpha: .08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.folder_open_outlined,
              color: blue,
              size: 21,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  serviceLabel(s.name),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: ink,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  s.device,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10),
                ),
              ],
            ),
          ),
          const Icon(Icons.north_east, size: 14, color: Color(0xFF9AA7BC)),
        ],
      ),
    ),
  );
  String serviceLabel(String name) {
    final parts = name.split('|');
    return parts.length >= 3
        ? '${parts.last.toUpperCase()} · ${parts[parts.length - 2]}'
        : name.replaceAll('_', ' · ');
  }

  Widget activityRow(Activity a) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        Icon(
          a.error ? Icons.error_outline : Icons.check_circle_outline,
          color: a.error ? const Color(0xFFD27A61) : green,
          size: 15,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            a.message,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11),
          ),
        ),
        const SizedBox(width: 15),
        Text(
          '${a.error ? c.tr('错误', 'ERROR') : c.tr('信息', 'INFO')}  '
          '${MaterialLocalizations.of(context).formatShortDate(a.time)} '
          '${a.time.hour.toString().padLeft(2, '0')}:${a.time.minute.toString().padLeft(2, '0')}:${a.time.second.toString().padLeft(2, '0')}',
          style: const TextStyle(fontSize: 10, color: Color(0xFF9AA5B7)),
        ),
      ],
    ),
  );
  Widget empty(
    String title,
    String description,
    IconData icon, {
    String? action,
    VoidCallback? onTap,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 12),
    child: Center(
      child: Column(
        children: [
          Icon(icon, size: 36, color: const Color(0xFFA9B9D2)),
          const SizedBox(height: 13),
          Text(
            title,
            style: TextStyle(
              color: ink,
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            description,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, height: 1.7),
          ),
          if (action != null) ...[
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onTap, child: Text(action)),
          ],
        ],
      ),
    ),
  );
  Widget devicesPage() {
    final list = orderedDevices()
        .where(
          (d) =>
              (d.name.toLowerCase().contains(query.toLowerCase()) ||
                  d.address.contains(query) ||
                  d.key.contains(query.toLowerCase())) &&
              (deviceFilter == '全部' ||
                  (deviceFilter == '在线' ? d.online : !d.online)),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                c.tr('通过公钥连接设备', 'Connect with a device public key'),
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                c.tr(
                  '同账号设备会自动显示在下方，可直接连接。连接其他设备时，可以输入对方的公钥。',
                  'Your account devices appear below and are trusted automatically. Use a public key to connect to other devices.',
                ),
                style: TextStyle(fontSize: 12, height: 1.7),
              ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: c.connected && !c.busy ? addTrustedNode : null,
                    icon: const Icon(Icons.verified_user_outlined, size: 16),
                    label: Text(c.tr('添加信任节点', 'Add trusted node')),
                  ),
                  TextButton(
                    onPressed: c.connected || c.gateway.accountPeers.isNotEmpty
                        ? trustList
                        : null,
                    child: Text(c.tr('管理信任', 'Manage trust')),
                  ),
                  TextButton(
                    onPressed: c.snapshot.publicKey.isEmpty
                        ? null
                        : () => copy(
                            c.snapshot.publicKey,
                            c.tr(
                              '本机公钥，请交给对方添加信任',
                              'Share this device’s public key with the other device',
                            ),
                          ),
                    child: Text(
                      c.tr('复制本机公钥给对方', 'Copy this device’s public key'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        Wrap(
          spacing: 9,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final filter in ['全部', '在线', '离线'])
              ChoiceChip(
                label: Text(switch (filter) {
                  '在线' => c.tr('在线', 'Online'),
                  '离线' => c.tr('离线', 'Offline'),
                  _ => c.tr('全部', 'All'),
                }),
                selected: deviceFilter == filter,
                onSelected: (_) => update(() => deviceFilter = filter),
                showCheckmark: false,
              ),
            SizedBox(
              width: 260,
              child: TextField(
                controller: search,
                onChanged: (s) => update(() => query = s),
                decoration: InputDecoration(
                  hintText: c.tr('搜索名称、地址或公钥', 'Search name, address, or key'),
                  prefixIcon: Icon(Icons.search, size: 19),
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        if (list.isEmpty)
          panel(
            child: empty(
              query.isNotEmpty
                  ? c.tr('没有找到匹配的设备', 'No matching devices')
                  : c.tr('设备的故事，从连接开始', 'No devices yet'),
              c.tr(
                '在另一台设备上用同一账号激活 Gullix，即可在这里看到它。',
                'Activate Gullix on another device with the same account to see it here.',
              ),
              Icons.devices_other_rounded,
              action: c.tr('添加设备', 'Add device'),
              onTap: c.connected ? addDevice : null,
            ),
          ),
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth > 1000
                ? 3
                : constraints.maxWidth > 560
                ? 2
                : 1;
            final cardWidth = (constraints.maxWidth - (cols - 1) * 18) / cols;
            return Wrap(
              spacing: 18,
              runSpacing: 18,
              children: [
                for (final d in list)
                  SizedBox(
                    width: cardWidth,
                    child: panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(deviceIcon(d.name), color: blue, size: 29),
                              const Spacer(),
                              IconButton(
                                tooltip: c.tr('收藏设备', 'Favorite device'),
                                onPressed: () => c.favorite(d.key),
                                icon: Icon(
                                  c.favorites.contains(d.key)
                                      ? Icons.star_rounded
                                      : Icons.star_border_rounded,
                                  color: c.favorites.contains(d.key)
                                      ? const Color(0xFFDEAC48)
                                      : const Color(0xFFAAB4C5),
                                  size: 21,
                                ),
                              ),
                              if (d.status != 'unconnected')
                                PopupMenuButton<String>(
                                  tooltip: c.tr('设备操作', 'Device actions'),
                                  onSelected: (v) => perform(
                                    () => c.gateway.deviceAction(
                                      d.key.isEmpty ? d.name : d.key,
                                      v,
                                    ),
                                    success: v == 'disconnect'
                                        ? c.tr('已断开设备', 'Device disconnected')
                                        : v == 'remove'
                                        ? c.tr('已移除设备', 'Device removed')
                                        : c.tr(
                                            '已发送重连请求',
                                            'Reconnect requested',
                                          ),
                                  ),
                                  itemBuilder: (_) => [
                                    PopupMenuItem(
                                      value: d.online
                                          ? 'disconnect'
                                          : 'reconnect',
                                      child: Text(
                                        d.online
                                            ? c.tr('断开连接', 'Disconnect')
                                            : c.tr('重新连接', 'Reconnect'),
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'remove',
                                      child: Text(
                                        c.tr('移除设备', 'Remove device'),
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                          const SizedBox(height: 17),
                          Text(
                            d.name,
                            style: TextStyle(
                              color: ink,
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 9),
                          Text(
                            d.address.isEmpty ? shortKey(d.key) : d.address,
                            style: const TextStyle(
                              fontSize: 11,
                              fontFamily: 'Consolas',
                            ),
                          ),
                          if (d.accountPeer) ...[
                            const SizedBox(height: 8),
                            accountPeerBadge(),
                          ],
                          const SizedBox(height: 19),
                          Row(
                            children: [
                              statusPill(
                                deviceStatus(d),
                                d.online ? green : const Color(0xFF98A2B4),
                              ),
                              const Spacer(),
                              Text(
                                c.tr(
                                  '${d.services} 项转发',
                                  '${d.services} forwards',
                                ),
                                style: const TextStyle(fontSize: 11),
                              ),
                            ],
                          ),
                          const SizedBox(height: 17),
                          const Divider(height: 1),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              TextButton(
                                onPressed: () => deviceDetails(d),
                                child: Text(
                                  c.tr('设备详情', 'Device details'),
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                              const Spacer(),
                              if (d.accountPeer && !d.online)
                                TextButton(
                                  onPressed: c.connected && !c.busy
                                      ? () => perform(
                                          () => c.gateway.connectKey(d.key),
                                          success: c.tr(
                                            '已连接设备',
                                            'Device connected',
                                          ),
                                        )
                                      : null,
                                  child: Text(c.tr('连接', 'Connect')),
                                )
                              else
                                TextButton.icon(
                                  onPressed: d.online && c.connected
                                      ? () => accessService(initialDevice: d)
                                      : null,
                                  icon: const Icon(
                                    Icons.arrow_outward,
                                    size: 15,
                                  ),
                                  label: Text(
                                    c.tr('访问服务', 'Access service'),
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 22),
        infoBox(
          c.tr(
            '设备身份通过公钥校验。未知设备接入时，由接收方选择接受、拒绝或屏蔽。',
            'Gullix verifies device public keys. The receiving device can accept, decline, or block an unknown peer.',
          ),
          Icons.verified_user_outlined,
        ),
      ],
    );
  }

  Widget servicesPage() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (var i = 0; i < 2; i++)
            ChoiceChip(
              label: Text(
                i == 0
                    ? c.tr(
                        '我正在访问  ${c.snapshot.active.where((s) => !s.hosting).length}',
                        'Active  ${c.snapshot.active.where((s) => !s.hosting).length}',
                      )
                    : c.tr(
                        '我发布的服务  ${c.snapshot.published.length}',
                        'Published  ${c.snapshot.published.length}',
                      ),
              ),
              selected: serviceTab == i,
              showCheckmark: false,
              onSelected: (_) => update(() => serviceTab = i),
            ),
        ],
      ),
      const SizedBox(height: 21),
      infoBox(
        serviceTab == 0
            ? c.tr(
                '把对方发布的服务映射到本机端口，然后通过本地地址访问。',
                'Map a remote service to a local port and access it at the local address.',
              )
            : c.tr(
                '同账号设备默认可访问已发布的服务。其他设备可在设备权限中按目标地址和端口授权。',
                'Same-account devices can access published services by default. Grant access to other devices by target address and port in Device permissions.',
              ),
        serviceTab == 0 ? Icons.login_rounded : Icons.share_outlined,
      ),
      const SizedBox(height: 20),
      panel(
        child: Column(
          children: [
            sectionTitle(
              serviceTab == 0
                  ? c.tr('访问中的服务', 'Active connections')
                  : c.tr('本机发布的服务', 'Published services'),
              action: !mobile
                  ? null
                  : serviceTab == 0
                  ? c.tr('访问远端服务', 'Access remote service')
                  : c.tr('发布本地服务', 'Publish local service'),
              onTap: !c.connected || c.busy
                  ? null
                  : (serviceTab == 0 ? accessService : publishService),
            ),
            const SizedBox(height: 14),
            if (serviceTab == 0) ...[
              if (c.snapshot.active.where((s) => !s.hosting).isEmpty)
                empty(
                  c.tr('还没有访问中的服务', 'No active services'),
                  c.tr(
                    '选择一台在线设备，查看它发布的服务。',
                    'Choose an online device to see its published services.',
                  ),
                  Icons.link_rounded,
                ),
              for (final s in c.snapshot.active.where((s) => !s.hosting))
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 0,
                  ),
                  leading: const Icon(Icons.swap_horiz_rounded, color: blue),
                  title: Text(
                    serviceLabel(s.name),
                    style: TextStyle(
                      color: ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    '${s.device}  ·  ${s.local}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  onTap: () => serviceDetails(s),
                  trailing: OutlinedButton(
                    onPressed: c.busy
                        ? null
                        : () => perform(
                            () => c.gateway.closeService(
                              s.deviceKey.isEmpty ? s.device : s.deviceKey,
                              s.name,
                            ),
                            success: c.tr('已停止访问该服务', 'Service disconnected'),
                          ),
                    child: Text(c.tr('停止访问', 'Disconnect service')),
                  ),
                ),
            ],
            if (serviceTab == 1) ...[
              if (c.snapshot.published.isEmpty)
                empty(
                  c.tr('把你的服务带到远方', 'Publish a service'),
                  c.tr(
                    '例如本地网页、SSH、游戏服务器，支持 TCP / UDP。',
                    'Share a local site, SSH, or game server over TCP or UDP.',
                  ),
                  Icons.cloud_upload_outlined,
                ),
              for (final s in c.snapshot.published)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 0,
                  ),
                  leading: const Icon(Icons.outbox_outlined, color: green),
                  title: Text(
                    s.note.isEmpty ? serviceLabel(s.name) : s.note,
                    style: TextStyle(
                      color: ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    '${s.protocol.toUpperCase()}  ·  ${s.address}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  trailing: OutlinedButton(
                    onPressed: c.busy
                        ? null
                        : () => confirmAction(
                            c.tr('取消发布服务？', 'Unpublish this service?'),
                            c.tr(
                              '已建立的转发可能继续运行，请在设备详情中检查活跃转发。',
                              'Existing forwards may continue. Check active forwards in Device details.',
                            ),
                            () => c.gateway.deletePublished(s.name),
                            c.tr('已取消发布', 'Service unpublished'),
                          ),
                    child: Text(c.tr('取消发布', 'Unpublish')),
                  ),
                ),
            ],
          ],
        ),
      ),
    ],
  );
  Widget infoBox(String text, IconData icon) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: blue.withValues(alpha: dark ? .1 : .055),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        Icon(icon, color: blue, size: 19),
        const SizedBox(width: 11),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 11,
              height: 1.7,
              color: dark ? const Color(0xFFA5BDE9) : const Color(0xFF647FA8),
            ),
          ),
        ),
      ],
    ),
  );
  Widget connectionHistoryCard() {
    final query = historyQuery.trim().toLowerCase();
    final connections = c.connections;
    final matches = connections
        .where(
          (peer) =>
              (!historyStarredOnly || c.isHistoryStarred(peer)) &&
              (peer.name.toLowerCase().contains(query) ||
                  peer.key.toLowerCase().contains(query)),
        )
        .toList();
    matches.sort((a, b) {
      final starOrder =
          (c.isHistoryStarred(b) ? 1 : 0) - (c.isHistoryStarred(a) ? 1 : 0);
      return starOrder != 0
          ? starOrder
          : b.connectedAt.compareTo(a.connectedAt);
    });
    return panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          sectionTitle(c.tr('连接历史', 'Connection history')),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: historyQuery,
                  onChanged: (value) => update(() => historyQuery = value),
                  decoration: InputDecoration(
                    hintText: c.tr('搜索设备名或公钥', 'Search name or public key'),
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                isSelected: historyStarredOnly,
                tooltip: c.tr('只看收藏', 'Show favorites only'),
                onPressed: () =>
                    update(() => historyStarredOnly = !historyStarredOnly),
                icon: const Icon(Icons.star_outline),
                selectedIcon: const Icon(
                  Icons.star_rounded,
                  color: Colors.amber,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (matches.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                connections.isEmpty
                    ? c.tr(
                        '成功连接的设备会出现在这里。',
                        'Devices appear here after a successful connection.',
                      )
                    : c.tr('没有符合条件的历史记录。', 'No matching connections.'),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 330),
              child: ListView.builder(
                primary: false,
                shrinkWrap: true,
                itemCount: matches.length,
                itemBuilder: (context, index) {
                  final peer = matches[index];
                  final localTime = peer.connectedAt.toLocal();
                  final localizations = MaterialLocalizations.of(context);
                  final date = localizations.formatCompactDate(localTime);
                  final time = localizations.formatTimeOfDay(
                    TimeOfDay.fromDateTime(localTime),
                  );
                  final starred = c.isHistoryStarred(peer);
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(peer.name, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      '$date $time · ${shortKey(peer.key)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: starred
                              ? c.tr('取消收藏', 'Remove from favorites')
                              : c.tr('加星收藏', 'Add to favorites'),
                          onPressed: () => c.toggleHistoryStar(peer),
                          icon: starred
                              ? const Icon(
                                  Icons.star_rounded,
                                  color: Colors.amber,
                                )
                              : const Icon(Icons.star_outline),
                        ),
                        PopupMenuButton<String>(
                          tooltip: c.tr('历史操作', 'History actions'),
                          onSelected: (action) async {
                            if (action == 'connect') {
                              await perform(
                                () => c.gateway.connectKey(peer.key),
                              );
                            } else {
                              await c.deleteHistory(peer);
                            }
                          },
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: 'connect',
                              enabled: c.connected && !c.busy,
                              child: Text(c.tr('重新连接', 'Reconnect')),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(c.tr('删除记录', 'Delete entry')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget settingsPage() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            sectionTitle(c.tr(mobile ? '这台设备' : '这台电脑', 'This device')),
            settingRow(
              Icons.verified_user_outlined,
              c.tr('官网账号与激活', 'Account and activation'),
              c.gateway.demo
                  ? c.tr('浏览器演示', 'Browser demo')
                  : (c.gateway.activated
                        ? c.tr(
                            '已绑定账号：${c.gateway.accountName} · 启动时在线验证',
                            'Account: ${c.gateway.accountName} · Verified on startup',
                          )
                        : c.tr(
                            '尚未激活 · 在 2t2t.top 控制台获取 Key',
                            'Not activated · Get a key from the 2t2t.top dashboard',
                          )),
              TextButton(
                onPressed: c.busy || !c.gateway.initialized || c.gateway.demo
                    ? null
                    : activateDevice,
                child: Text(c.tr('导入 Key', 'Import key')),
              ),
            ),
            const Divider(),
            if (!c.connected) ...[
              const SizedBox(height: 12),
              infoBox(
                c.error ??
                    c.tr(
                      mobile ? '启动核心后即可连接设备和转发服务。' : '本地核心未连接，以下设备信息可能来自上次连接。',
                      mobile
                          ? 'Start the core to connect to devices and forward services.'
                          : 'The local core is offline. Device information may be from the previous session.',
                    ),
                Icons.info_outline,
              ),
            ],
            const SizedBox(height: 14),
            settingRow(
              Icons.computer_outlined,
              c.tr('设备名称', 'Device name'),
              c.snapshot.name,
              TextButton(
                onPressed: !c.connected ? null : renameDevice,
                child: Text(c.tr('修改', 'Edit')),
              ),
            ),
            const Divider(),
            settingRow(
              Icons.fingerprint_rounded,
              c.tr('设备公钥', 'Device public key'),
              c.snapshot.publicKey.isEmpty
                  ? c.tr('初始化身份后生成', 'Generated when you create an identity')
                  : shortKey(c.snapshot.publicKey),
              IconButton(
                tooltip: c.tr('复制完整公钥', 'Copy full public key'),
                onPressed: c.snapshot.publicKey.isEmpty
                    ? null
                    : () => copy(
                        c.snapshot.publicKey,
                        c.tr('设备公钥', 'Device public key'),
                      ),
                icon: const Icon(Icons.copy, size: 18),
              ),
            ),
            const Divider(),
            settingRow(
              Icons.folder_outlined,
              c.tr('数据目录', 'Data directory'),
              c.gateway.dataDirectory,
              IconButton(
                tooltip: c.tr('打开数据目录', 'Open data directory'),
                onPressed: kIsWeb || mobile
                    ? null
                    : () => openDataDirectory(c.gateway.dataDirectory),
                icon: const Icon(Icons.folder_open_outlined, size: 19),
              ),
            ),
            const Divider(),
            settingRow(
              Icons.language_rounded,
              'Language/语言',
              c.tr('客户端显示语言', 'Display language'),
              MenuAnchor(
                menuChildren: [
                  for (final option in const {
                    'zh': '简体中文',
                    'en': 'English',
                  }.entries)
                    MenuItemButton(
                      leadingIcon: Icon(
                        c.language == option.key
                            ? Icons.check
                            : Icons.language_outlined,
                        size: 17,
                      ),
                      onPressed: () => c.setLanguage(option.key),
                      child: Text(option.value),
                    ),
                ],
                builder: (context, menu, child) => OutlinedButton.icon(
                  onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                  icon: const Icon(Icons.expand_more, size: 19),
                  iconAlignment: IconAlignment.end,
                  label: Text(c.english ? 'English' : '简体中文'),
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 20),
      panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            sectionTitle(c.tr('外观与运行方式', 'Appearance and startup')),
            const SizedBox(height: 15),
            settingRow(
              Icons.palette_outlined,
              c.tr('外观主题', 'Theme'),
              c.tr('选择你喜欢的界面风格', 'Choose a theme'),
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(
                    value: 'light',
                    icon: Icon(Icons.light_mode_outlined, size: 16),
                    label: Text(c.tr('浅色', 'Light')),
                  ),
                  ButtonSegment(
                    value: 'dark',
                    icon: Icon(Icons.dark_mode_outlined, size: 16),
                    label: Text(c.tr('深色', 'Dark')),
                  ),
                  ButtonSegment(
                    value: 'system',
                    icon: Icon(Icons.brightness_auto_outlined, size: 16),
                    label: Text(c.tr('系统', 'System')),
                  ),
                ],
                selected: {c.theme},
                onSelectionChanged: (v) => c.setTheme(v.first),
              ),
            ),
            const Divider(),
            if (!mobile) ...[
              settingRow(
                Icons.power_settings_new_rounded,
                c.tr('开机启动', 'Start on sign-in'),
                c.tr(
                  '登录 Windows 后启动客户端',
                  'Launch Gullix when you sign in to Windows',
                ),
                Switch(
                  value: c.autoStart,
                  onChanged: kIsWeb
                      ? null
                      : (v) async {
                          try {
                            await setStartup(v);
                            await c.setAutoStart(v);
                          } catch (e) {
                            toast(AppController.readableError(e), error: true);
                          }
                        },
                ),
              ),
              const Divider(),
              settingRow(
                Icons.minimize_rounded,
                c.tr('关闭窗口后留在托盘', 'Keep running in the system tray'),
                c.tr(
                  '继续保持设备连接与服务运行',
                  'Keep device connections and services running',
                ),
                Switch(
                  value: c.closeToTray,
                  onChanged: kIsWeb ? null : c.setCloseToTray,
                ),
              ),
              if (!kIsWeb) ...[
                const Divider(),
                settingRow(
                  Icons.bug_report_outlined,
                  c.tr('自动上报错误', 'Automatically report errors'),
                  c.tr(
                    '默认开启，发送错误类别、版本和可用的代码位置。设备已绑定时会附带设备公钥与账号名，可随时关闭。',
                    'Enabled by default. Sends the error category, version and available source location. Bound devices include their public key and account name. You can turn this off anytime.',
                  ),
                  Switch(
                    value: c.errorReporting,
                    onChanged: c.setErrorReporting,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
      const SizedBox(height: 20),
      panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            sectionTitle(c.tr('核心与信任', 'Core and trust')),
            const SizedBox(height: 14),
            if (!kIsWeb && !c.gateway.demo) ...[
              settingRow(
                Icons.power_settings_new_rounded,
                c.tr('打开 Gullix 时启动核心', 'Start core when opening Gullix'),
                c.canStartCoreOnLaunch
                    ? c.tr(
                        '打开应用时验证设备绑定并启动核心',
                        'Verify the linked device and start the core on launch',
                      )
                    : c.tr(
                        '激活本机设备后可开启',
                        'Activate this device to enable automatic startup',
                      ),
                Switch(
                  value: c.startCoreOnLaunch,
                  onChanged: c.canStartCoreOnLaunch || c.startCoreOnLaunch
                      ? c.setStartCoreOnLaunch
                      : null,
                ),
              ),
              const Divider(),
            ],
            settingRow(
              Icons.cell_tower_outlined,
              c.tr('自动寻址', 'Device discovery'),
              c.connected && c.snapshot.bestLighthouse != null
                  ? c.tr(
                      '${c.snapshot.bestLighthouse!.name} · 发现服务可用 · ${c.snapshot.bestLighthouse!.latencyMs} ms',
                      '${c.snapshot.bestLighthouse!.name} · Discovery available · ${c.snapshot.bestLighthouse!.latencyMs} ms',
                    )
                  : c.gateway.usesCustomLighthouse
                  ? '${c.gateway.customLighthouse?.name ?? ''} · ${c.lighthouseLabel}'
                  : '${c.tr('自动灯塔', 'Automatic')} · ${c.lighthouseLabel}',
              TextButton(
                onPressed: lighthouseSettings,
                child: Text(c.tr('选择灯塔', 'Choose lighthouse')),
              ),
            ),
            const Divider(),
            settingRow(
              Icons.memory_outlined,
              c.tr('本地核心', 'Local core'),
              c.connected
                  ? (c.gateway.ownsProcess
                        ? c.tr('已连接 · 由本客户端启动', 'Connected · Started by Gullix')
                        : c.tr(
                            '已连接 · 独立运行',
                            'Connected · Running independently',
                          ))
                  : backgroundCore
                  ? c.tr('正在连接后台核心', 'Connecting to the background core')
                  : c.tr('未连接', 'Disconnected'),
              Wrap(
                spacing: 8,
                children: [
                  if (backgroundCore && !c.connected)
                    OutlinedButton(
                      onPressed: c.busy ? null : confirmStop,
                      child: Text(c.tr('停止核心', 'Stop core')),
                    ),
                  OutlinedButton(
                    onPressed: c.busy
                        ? null
                        : () => perform(
                            c.gateway.restart,
                            success: c.tr('核心已重新启动', 'Core restarted'),
                          ),
                    child: Text(c.tr('重启核心', 'Restart core')),
                  ),
                  OutlinedButton(
                    onPressed: showActivity,
                    child: Text(c.tr('诊断记录', 'Diagnostics log')),
                  ),
                ],
              ),
            ),
            const Divider(),
            if (mobile && !c.gateway.demo) ...[
              settingRow(
                Icons.battery_saver_outlined,
                c.tr('后台运行', 'Background operation'),
                c.tr(
                  '如果锁屏后经常断连，可在系统电池设置中允许 Gullix 后台运行。这可能增加耗电量。',
                  'If connections drop when the screen locks, allow Gullix to run in the background in Android battery settings. This may increase battery use.',
                ),
                TextButton(
                  onPressed: openAndroidBatterySettings,
                  child: Text(c.tr('电池设置', 'Battery settings')),
                ),
              ),
              const Divider(),
            ],
            settingRow(
              Icons.speed_outlined,
              c.tr('IPv6 加速', 'Prefer IPv6'),
              c.tr(
                '双方启用且有可用 IPv6 路径时优先直连，失败后回退 IPv4',
                'Try IPv6 first when both devices enable it and have a usable route, then fall back to IPv4.',
              ),
              Switch(
                value: c.snapshot.preferIPv6,
                onChanged: c.connected && !c.busy
                    ? (value) => perform(
                        () => c.gateway.setPreferIPv6(value),
                        success: value
                            ? c.tr('已启用 IPv6 优先', 'IPv6 preference enabled')
                            : c.tr('已关闭 IPv6 优先', 'IPv6 preference disabled'),
                      )
                    : null,
              ),
            ),
            const Divider(),
            settingRow(
              Icons.lan_outlined,
              c.tr('网络诊断与地图', 'Network diagnostics and map'),
              c.snapshot.networkSummary.isEmpty
                  ? c.tr('等待核心上报', 'Waiting for the core')
                  : c.snapshot.networkSummary,
              TextButton(
                onPressed: c.connected ? showTopology : null,
                child: Text(c.tr('网络地图', 'Network map')),
              ),
            ),
            const Divider(),
            settingRow(
              Icons.hub_outlined,
              c.tr('TUN 模式组网', 'TUN networking'),
              !c.connected
                  ? c.tr(
                      mobile
                          ? '启动核心后可开启，Android 会请求 VPN 授权。'
                          : '启动核心后可设置，双方都需开启 TUN。',
                      mobile
                          ? 'Start the core, then allow the Android VPN connection.'
                          : 'Start the core first, then enable TUN on both devices.',
                    )
                  : c.snapshot.tunEnabled
                  ? c.tr(
                      '已允许 · ${c.snapshot.devices.where((d) => d.tun.isNotEmpty).length} 条虚拟连接；双方就绪后自动协商',
                      'Enabled · ${c.snapshot.devices.where((d) => d.tun.isNotEmpty).length} virtual connections',
                    )
                  : mobile
                  ? c.tr(
                      '开启时会请求 Android VPN 授权。双方都需开启 TUN。',
                      'Android requests VPN permission when you enable TUN. Enable it on both devices.',
                    )
                  : macOS
                  ? c.tr(
                      '开启时请确认 macOS 的管理员授权弹窗。双方都需开启 TUN。',
                      'Approve the macOS authorization prompt when enabling TUN. Enable TUN on both devices.',
                    )
                  : c.tr(
                      '未开启。建立连接后，在双方设备上开启 TUN。',
                      'Off. After connecting, enable TUN on both devices.',
                    ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Switch(
                    value: c.snapshot.tunEnabled,
                    onChanged: c.connected && !c.busy ? toggleTun : null,
                  ),
                  if (mobile)
                    TextButton(
                      onPressed: c.busy ? null : openAndroidVpnSettings,
                      child: Text(c.tr('系统 VPN 设置', 'Android VPN settings')),
                    ),
                ],
              ),
            ),
            const Divider(),
            settingRow(
              Icons.verified_user_outlined,
              c.tr('信任列表', 'Trusted devices'),
              c.tr(
                '手动授权 ${c.snapshot.trustedDevices.length} 台 · 同账号 ${c.gateway.accountPeers.length} 台',
                '${c.snapshot.trustedDevices.length} manually trusted · ${c.gateway.accountPeers.length} on this account',
              ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: c.connected && !c.busy ? addTrustedNode : null,
                    child: Text(c.tr('添加信任节点', 'Add trusted node')),
                  ),
                  TextButton(
                    onPressed: c.connected || c.gateway.accountPeers.isNotEmpty
                        ? trustList
                        : null,
                    child: Text(c.tr('管理信任', 'Manage trust')),
                  ),
                ],
              ),
            ),
            const Divider(),
            settingRow(
              Icons.block_outlined,
              c.tr('黑名单', 'Blacklist'),
              c.tr('按设备公钥屏蔽连接请求', 'Block connections by device public key'),
              OutlinedButton(
                onPressed: c.connected ? manageBlacklist : null,
                child: Text(c.tr('管理黑名单', 'Manage blacklist')),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 20),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            ListTile(
              leading: Image.asset(
                'assets/branding/gullix.png',
                width: 40,
                height: 40,
              ),
              title: Text(c.tr('关于我们', 'About us')),
              subtitle: const Text('Gullix · v$gullixVersion'),
              trailing: const Icon(Icons.chevron_right),
              onTap: showAbout,
            ),
            _CoreVersionTile(
              gateway: c.gateway,
              connected: c.connected,
              busy: c.busy,
              english: c.english,
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 12, bottom: 6),
              child: TextButton(
                onPressed: checkForUpdates,
                child: Text(c.tr('检查更新', 'Check for updates')),
              ),
            ),
          ],
        ),
      ),
    ],
  );
  Future<void> openAndroidBatterySettings() async {
    try {
      await const MethodChannel(
        'top.gullix/runtime',
      ).invokeMethod<void>('openBatterySettings');
    } on PlatformException {
      toast(
        c.tr(
          '请在系统设置中搜索「电池优化」，再选择 Gullix。',
          'Search for battery optimization in Android Settings and select Gullix.',
        ),
        error: true,
      );
    }
  }

  Widget settingRow(
    IconData icon,
    String title,
    String description,
    Widget trailing,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 420;
      final details = Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                color: ink,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              description,
              style: const TextStyle(fontSize: 11),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: compact
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 21, color: const Color(0xFF8A9CB9)),
                      const SizedBox(width: 12),
                      details,
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 33, top: 10),
                    child: trailing,
                  ),
                ],
              )
            : Row(
                children: [
                  Icon(icon, size: 21, color: const Color(0xFF8A9CB9)),
                  const SizedBox(width: 15),
                  details,
                  const SizedBox(width: 18),
                  trailing,
                ],
              ),
      );
    },
  );
  String shortKey(String key) => key.length < 24
      ? key
      : '${key.substring(0, 16)} … ${key.substring(key.length - 12)}';
}

class _CoreVersionTile extends StatefulWidget {
  const _CoreVersionTile({
    required this.gateway,
    required this.connected,
    required this.busy,
    required this.english,
  });

  final CoreGateway gateway;
  final bool connected, busy, english;

  @override
  State<_CoreVersionTile> createState() => _CoreVersionTileState();
}

class _CoreVersionTileState extends State<_CoreVersionTile> {
  late Future<String?> _version;

  @override
  void initState() {
    super.initState();
    _version = widget.gateway.coreVersion();
  }

  @override
  void didUpdateWidget(covariant _CoreVersionTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gateway != widget.gateway ||
        oldWidget.connected != widget.connected ||
        (oldWidget.busy && !widget.busy)) {
      _version = widget.gateway.coreVersion();
    }
  }

  String tr(String chinese, String english) =>
      widget.english ? english : chinese;

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: _version,
    builder: (context, snapshot) {
      final version = snapshot.connectionState == ConnectionState.done
          ? snapshot.data ?? tr('无法获取版本', 'Version unavailable')
          : tr('正在读取…', 'Reading version…');
      return ListTile(
        leading: const Icon(Icons.memory_outlined),
        title: Text(tr('内核版本', 'Core version')),
        subtitle: Text(
          widget.gateway.demo
              ? tr('浏览器演示无本地内核', 'No local core in the browser demo')
              : version,
        ),
      );
    },
  );
}

class TrafficPainter extends CustomPainter {
  TrafficPainter(List<double> values, this.dark) : values = List.of(values);
  final List<double> values;
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = (dark ? Colors.white : blue).withValues(alpha: .07)
      ..strokeWidth = 1;
    for (var i = 0; i < 4; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final maximum = math.max(1024, values.fold<double>(0, math.max) * 1.2);
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = size.width * i / (values.length - 1),
          y = size.height - 8 - values[i] / maximum * (size.height - 12);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final area = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [blue.withValues(alpha: .22), blue.withValues(alpha: .01)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = blue
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(TrafficPainter old) =>
      !listEquals(old.values, values) || old.dark != dark;
}

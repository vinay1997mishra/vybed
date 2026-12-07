import 'package:material_ui/material_ui.dart';
import 'package:model_viewer_plus/model_viewer_plus.dart';

import '../app/app_state.dart';
import '../ui/tinni_style.dart';
import '../utils/nav_guard.dart';
import '../widgets/cosmetic_store_previews.dart';
import '../widgets/custom_asset_media_preview.dart';
import '../widgets/vehicle_entry_effect.dart';
import '../widgets/vip_animated_frame.dart';
import 'unique_id_store_screen.dart';

class CosmeticsShopScreen extends StatefulWidget {
  const CosmeticsShopScreen({
    super.key,
    required this.state,
    this.initialKind,
  });

  final AppState state;
  final String? initialKind;

  @override
  State<CosmeticsShopScreen> createState() => _CosmeticsShopScreenState();
}

class _StoreCategory {
  const _StoreCategory(this.label, this.kind, this.icon);
  final String label;
  final String kind;
  final IconData icon;
}

class _CosmeticsShopScreenState extends State<CosmeticsShopScreen> {
  static const _categories = <_StoreCategory>[
    _StoreCategory('Profile', 'profile_card', Icons.badge_rounded),
    _StoreCategory('Unique ID', 'unique_id', Icons.numbers_rounded),
    _StoreCategory('Ring', 'ring', Icons.diamond_rounded),
    _StoreCategory('Entrance', 'entry', Icons.auto_awesome_rounded),
    _StoreCategory('Vehicles', 'vehicle', Icons.directions_car_filled_rounded),
    _StoreCategory('VIP Banner', 'banner', Icons.flag_rounded),
    _StoreCategory('Chat Box', 'bubble', Icons.chat_bubble_rounded),
    _StoreCategory('Profile Background', 'profile_background', Icons.wallpaper_rounded),
    _StoreCategory('Frame', 'frame', Icons.account_box_rounded),
    _StoreCategory('Room Theme', 'theme', Icons.palette_rounded),
  ];

  static const _zeroCoinBuyFrameIds = <String>{
    'frame_crystal_aurora',
    'frame_neon_comet',
    'frame_rose_galaxy',
    'frame_solar_empress',
    'frame_emerald_dragon',
  };

  List<Map<String, dynamic>> _items = const [];
  List<Map<String, dynamic>> _owned = const [];
  bool _loading = true;
  bool _inventoryOnly = false;
  String? _loadError;
  int _categoryIndex = 0;
  final Set<String> _busy = <String>{};

  _StoreCategory get _category => _categories[_categoryIndex];

  @override
  void initState() {
    super.initState();
    final initial = widget.initialKind;
    if (initial != null) {
      final index = _categories.indexWhere((item) => item.kind == initial);
      if (index >= 0 && _categories[index].kind != 'unique_id') {
        _categoryIndex = index;
      }
    }
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final result = await widget.state.backend.cosmetics(
        userId: widget.state.userId,
      );
      if (!mounted) return;
      if (result?['ok'] != true || result?['items'] is! List) {
        final detail = result?['error']?.toString().trim() ?? '';
        setState(() {
          _loadError = detail.isEmpty
              ? 'Store catalog could not be loaded. Tap refresh to retry.'
              : 'Store request failed: ${detail.replaceAll('_', ' ')}. Tap refresh to retry.';
          _loading = false;
        });
        return;
      }

      final items = (result!['items'] as List)
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      final owned = (result['owned'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();

      // Render the catalog response first. A transient error during the
      // second request for equipped cosmetics must not blank the Store.
      setState(() {
        _items = items;
        _owned = owned;
        _loading = false;
        _loadError = items.isEmpty
            ? 'The Store catalog returned no items. Tap refresh to retry.'
            : null;
      });

      try {
        await widget.state.refreshCosmetics();
      } catch (_) {
        // Catalog loading succeeded; cosmetic-equipment refresh is separate.
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Could not connect to the Store. Tap refresh to retry.';
        _loading = false;
      });
    }
  }

  Map<String, dynamic>? _ownership(String id) {
    for (final row in _owned) {
      if (row['item_id']?.toString() == id) return row;
    }
    return null;
  }

  List<Map<String, dynamic>> get _visibleItems {
    if (_category.kind == 'unique_id') {
      return const <Map<String, dynamic>>[];
    }
    final rows = _items
        .where((item) =>
            item['kind']?.toString() == _category.kind &&
            (_inventoryOnly || item['reward_only'] != true))
        .toList();
    if (!_inventoryOnly) return rows;
    return rows
        .where((item) => _ownership(item['id']?.toString() ?? '') != null)
        .toList();
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _buy(Map<String, dynamic> item) async {
    final id = item['id']?.toString() ?? '';
    if (id.isEmpty || _busy.contains(id)) return;
    setState(() => _busy.add(id));
    final result = await widget.state.backend.purchaseCosmetic(
      userId: widget.state.userId,
      itemId: id,
    );
    await widget.state.refreshWallet();
    await _load();
    if (result?['ok'] == true) {
      _notice('${item['name']} bought. Equip it to use it.');
    } else {
      final error = result?['error']?.toString();
      _notice(
        switch (error) {
          'vip_level_required' =>
            'Active VIP${result?['required_level'] ?? item['min_vip_level']} is required.',
          'insufficient_coins' => 'Not enough coins.',
          'already_owned' => 'You already own this item.',
          _ => 'Purchase could not be completed.',
        },
      );
    }
    if (mounted) setState(() => _busy.remove(id));
  }

  Future<void> _send(Map<String, dynamic> item) async {
    final id = item['id']?.toString() ?? '';
    if (id.isEmpty || _busy.contains(id)) return;
    final controller = TextEditingController();
    final recipient = await NavGuard.showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Send ${item['name']}'),
        content: TextField(
          controller: controller,
          decoration:
              const InputDecoration(labelText: 'Recipient VybeD ID'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (recipient == null || recipient.isEmpty || !mounted) return;
    if (recipient == widget.state.userId ||
        recipient == widget.state.customVipId) {
      _notice('Choose another user ID.');
      return;
    }

    final confirm = await NavGuard.showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm gift'),
        content: Text(
          (int.tryParse(item['price_coins']?.toString() ?? '') ?? 0) <= 0
              ? '${item['name']} is free'
                  '${(int.tryParse(item['duration_days']?.toString() ?? '') ?? 0) <= 0 ? ' and permanent' : ''}. '
                  'Send to $recipient?'
              : '${item['name']} costs ${item['price_coins']} coins and lasts '
                  '${item['duration_days'] ?? 30} days. Send to $recipient?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() => _busy.add(id));
    final result = await widget.state.backend.purchaseCosmetic(
      userId: widget.state.userId,
      itemId: id,
      recipientUserId: recipient,
    );
    await widget.state.refreshWallet();
    if (!mounted) return;
    if (result?['ok'] == true) {
      _notice('${item['name']} sent to $recipient.');
    } else {
      final error = result?['error']?.toString();
      _notice(
        switch (error) {
          'vip_level_required' =>
            'The recipient needs active VIP${result?['required_level'] ?? item['min_vip_level']}.',
          'insufficient_coins' => 'Not enough coins.',
          'already_owned' => 'The recipient already owns this item.',
          'recipient_not_found' => 'Recipient ID was not found.',
          _ => 'Gift could not be sent.',
        },
      );
    }
    if (mounted) setState(() => _busy.remove(id));
  }

  Future<void> _equip(Map<String, dynamic> item) async {
    final id = item['id']?.toString() ?? '';
    if (id.isEmpty || _busy.contains(id)) return;
    setState(() => _busy.add(id));
    final result = await widget.state.backend.equipCosmetic(
      userId: widget.state.userId,
      itemId: id,
    );
    if (result?['ok'] == true) {
      _notice('${item['name']} equipped.');
      await widget.state.refreshCosmetics();
      await _load();
    } else {
      final error = result?['error']?.toString();
      _notice(
        error == 'vip_level_required'
            ? 'Required active VIP is not available.'
            : 'Could not equip this item.',
      );
    }
    if (mounted) setState(() => _busy.remove(id));
  }

  void _selectCategory(int index) {
    final item = _categories[index];
    if (item.kind == 'unique_id') {
      NavGuard.push<void>(context, 
        MaterialPageRoute<void>(
          builder: (_) => UniqueIdStoreScreen(state: widget.state),
        ),
      );
      return;
    }
    setState(() => _categoryIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    final products = _visibleItems;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text(
          'Store',
          style: TextStyle(
            color: TinniPalette.gold,
            fontWeight: FontWeight.w900,
          ),
        ),
        actions: [
          TextButton.icon(
            key: const Key('store-my-items'),
            onPressed: () =>
                setState(() => _inventoryOnly = !_inventoryOnly),
            icon: Icon(
              _inventoryOnly
                  ? Icons.storefront_rounded
                  : Icons.backpack_rounded,
            ),
            label: Text(_inventoryOnly ? 'Store' : 'My items'),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: TinniBackground(
        child: Row(
          children: [
            SizedBox(
              width: 82,
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
                itemCount: _categories.length,
                itemBuilder: (_, index) {
                  final item = _categories[index];
                  final selected = index == _categoryIndex &&
                      item.kind != 'unique_id';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: InkWell(
                      key: Key('store-category-${item.kind}'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _selectCategory(index),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? TinniPalette.deepGold.withValues(alpha: .22)
                              : const Color(0xFF37275C),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: selected
                                ? TinniPalette.gold
                                : TinniPalette.bronze,
                          ),
                        ),
                        child: Column(
                          children: [
                            Icon(
                              item.icon,
                              color: selected
                                  ? TinniPalette.gold
                                  : TinniPalette.muted,
                              size: 20,
                            ),
                            const SizedBox(height: 5),
                            Text(
                              item.label,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: selected
                                    ? TinniPalette.gold
                                    : TinniPalette.muted,
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const VerticalDivider(
              width: 1,
              color: TinniPalette.bronze,
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : products.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: _loadError != null
                                ? Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.storefront_outlined,
                                        size: 36,
                                        color: TinniPalette.gold,
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        _loadError!,
                                        textAlign: TextAlign.center,
                                      ),
                                      const SizedBox(height: 12),
                                      FilledButton.icon(
                                        onPressed: _loading ? null : _load,
                                        icon: const Icon(Icons.refresh_rounded),
                                        label: const Text('Retry'),
                                      ),
                                    ],
                                  )
                                : Text(
                                    _inventoryOnly
                                        ? 'No owned ${_category.label} items'
                                        : 'No ${_category.label} items available',
                                    textAlign: TextAlign.center,
                                  ),
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: GridView.builder(
                            physics:
                                const AlwaysScrollableScrollPhysics(),
                            padding:
                                const EdgeInsets.fromLTRB(8, 8, 8, 28),
                            itemCount: products.length,
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 9,
                              mainAxisSpacing: 9,
                              childAspectRatio: .70,
                            ),
                            itemBuilder: (_, index) =>
                                _productCard(products[index]),
                          ),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _kindIcon(String kind) => switch (kind) {
        'profile_card' => Icons.badge_rounded,
        'ring' => Icons.circle_outlined,
        'profile_background' => Icons.wallpaper_rounded,
        'entry' => Icons.auto_awesome_rounded,
        'bubble' => Icons.chat_bubble_rounded,
        'vehicle' => Icons.directions_car_filled_rounded,
        'banner' => Icons.flag_rounded,
        'theme' => Icons.palette_rounded,
        _ => Icons.account_box_rounded,
      };

  Widget _preview(Map<String, dynamic> item, int tier) {
    final kind = item['kind']?.toString() ?? '';
    final id = item['id']?.toString() ?? '';
    final videoKey = item['video_key']?.toString().trim() ?? '';
    final glbKey = item['glb_key']?.toString().trim() ?? '';
    final assetImageKey = item['asset_key']?.toString().trim() ?? '';
    if (videoKey.isNotEmpty) {
      return CustomAssetMediaPreview(
        backend: widget.state.backend,
        mediaKey: videoKey,
        fit: BoxFit.contain,
        height: 150,
        fallback: TinniGlowIcon(icon: _kindIcon(kind), size: 30, boxSize: 66),
      );
    }
    if (glbKey.isNotEmpty) {
      return SizedBox(
        height: 150,
        width: double.infinity,
        child: ModelViewer(
          src: widget.state.backend.fileUrl(glbKey),
          alt: item['name']?.toString() ?? 'VybeD 3D asset',
          backgroundColor: const Color(0xFF100D1B),
          autoRotate: true,
          autoPlay: true,
          ar: false,
          cameraControls: false,
          disableZoom: true,
          shadowIntensity: 0.8,
        ),
      );
    }
    // Store items show their OWN art from the backend. Profile cards and
    // entrances are included here so they never fall through to the VIP
    // preview widgets below (Mr. Wrong: VIP items never show in the store).
    if ((kind == 'frame' ||
                kind == 'bubble' ||
                kind == 'vehicle' ||
                kind == 'profile_card' ||
                kind == 'entry') &&
            assetImageKey.isNotEmpty) {
      return SizedBox(
        height: 150,
        width: double.infinity,
        child: Image.network(
          widget.state.backend.fileUrl(assetImageKey),
          headers: widget.state.backend.fileHeaders,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => Center(
            child: TinniGlowIcon(icon: _kindIcon(kind), size: 30, boxSize: 66),
          ),
        ),
      );
    }
    if (kind == 'frame') {
      // Store cards must show the frame itself as a large open DP ring,
      // not as a tiny profile badge. The real user DP is only inserted
      // when the frame is equipped on profile/seat surfaces.
      return Center(
        child: FittedBox(
          fit: BoxFit.contain,
          child: VipAnimatedFrame(
            size: 132,
            enabled: true,
            level: tier,
            styleId: id,
            animationMs: (item['animation_ms'] as num?)?.toInt(),
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF0F0B16),
                border: Border.all(
                  color: Colors.white.withValues(alpha: .10),
                  width: 1,
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (kind == 'ring') {
      return Center(
        child: JewelryRingPreview(
          styleId: id,
          size: 112,
          imageProvider: item['asset_key']?.toString().isNotEmpty == true
              ? NetworkImage(
                  widget.state.backend.fileUrl(item['asset_key'].toString()),
                  headers: widget.state.backend.fileHeaders,
                )
              : null,
        ),
      );
    }
    if (kind == 'bubble') {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 10),
        child: BubbleCosmeticPreview(
          styleId: id,
          height: 96,
        ),
      );
    }
    // VIP items NEVER show in the store (Mr. Wrong). Profile cards and
    // entrances with no own art show a generic icon instead of the VIP
    // preview widgets that used to load VIP art here.
    if (kind == 'profile_card' || kind == 'entry') {
      return Center(
        child: TinniGlowIcon(
          icon: _kindIcon(kind),
          size: 30,
          boxSize: 66,
        ),
      );
    }
    if (kind == 'vehicle') {
      return Padding(
        padding: const EdgeInsets.all(10),
        child: VehicleShowcase(
           level: tier.clamp(1, 18),
           styleId: id,
         ),
      );
    }
    return Center(
      child: TinniGlowIcon(
        icon: _kindIcon(kind),
        size: 30,
        boxSize: 66,
      ),
    );
  }

  Widget _productCard(Map<String, dynamic> item) {
    final id = item['id']?.toString() ?? '';
    final owned = _ownership(id);
    final active =
        owned?['active'] == true || owned?['active']?.toString() == '1';
    final requiredLevel =
        int.tryParse(item['min_vip_level']?.toString() ?? '') ?? 0;
    final tier =
        int.tryParse(item['tier']?.toString() ?? '') ?? requiredLevel;
    final price = int.tryParse(item['price_coins']?.toString() ?? '') ?? 0;
    final durationDays =
        int.tryParse(item['duration_days']?.toString() ?? '') ?? 0;
    final rewardOnly = item['reward_only'] == true;
    final zeroCoinBuy = price == 0 && _zeroCoinBuyFrameIds.contains(id);
    final canUse = requiredLevel <= 0 ||
        (widget.state.vipIsActive &&
            widget.state.vipLevel >= requiredLevel);
    final busy = _busy.contains(id);

    return Card(
      color: const Color(0xFF171322),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: BorderSide(
          color: active
              ? TinniPalette.gold
              : const Color(0xFF594C70),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Container(
              margin: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(13),
                gradient: const RadialGradient(
                  colors: [
                    Color(0xFF392653),
                    Color(0xFF16111F),
                  ],
                ),
              ),
              child: _preview(item, tier),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(9, 0, 9, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item['name']?.toString() ?? 'Effect',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 3),
                Text(
                  rewardOnly
                      ? 'Rocket reward • limited time'
                      : requiredLevel > 0
                          ? 'VIP$requiredLevel • ${durationDays <= 0 ? 'Permanent' : '$durationDays days'}'
                          : (durationDays <= 0 ? 'Permanent' : '$durationDays days'),
                  style: const TextStyle(
                    fontSize: 10,
                    color: Color(0xFFD0BBFF),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  rewardOnly
                      ? 'ROCKET REWARD'
                      : zeroCoinBuy
                          ? '0 COINS'
                          : (price <= 0 ? 'FREE' : '$price coins'),
                  style: const TextStyle(
                    color: TinniPalette.gold,
                    fontWeight: FontWeight.w800,
                    fontSize: 11,
                  ),
                ),
                const SizedBox(height: 6),
                if (active && canUse)
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: null,
                      icon: Icon(Icons.check_rounded),
                      label: Text('Using'),
                    ),
                  )
                else if (owned != null && canUse)
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: busy ? null : () => _equip(item),
                      child: Text(busy ? '…' : 'Use'),
                    ),
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: canUse
                            ? SizedBox(
                                height: 38,
                                child: FilledButton(
                                  style: FilledButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 4),
                                    visualDensity: VisualDensity.compact,
                                    textStyle: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  onPressed: busy ? null : () => _buy(item),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      busy
                                          ? '…'
                                          : (zeroCoinBuy
                                          ? 'Buy'
                                          : (price <= 0 ? 'Get Free' : 'Buy')),
                                      maxLines: 1,
                                      softWrap: false,
                                    ),
                                  ),
                                ),
                              )
                            : SizedBox(
                                height: 38,
                                child: OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 4),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  onPressed: null,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      'VIP$requiredLevel',
                                      maxLines: 1,
                                      softWrap: false,
                                    ),
                                  ),
                                ),
                              ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: SizedBox(
                          height: 38,
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              visualDensity: VisualDensity.compact,
                              textStyle: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            onPressed: busy ? null : () => _send(item),
                            child: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Send',
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

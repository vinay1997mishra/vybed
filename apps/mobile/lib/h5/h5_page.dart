// H5 pages (VIP, Store, games) load from the backend in a WebView,
// so the app stays small and content updates without a new APK.
//
// The content base is stored in fragments (see hidden_url.dart), hidden-
// style, so the backend address never shows in the app code.
import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../app/app_state.dart';
import '../core/hidden_url.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import '../infra/backend_api.dart';
import '../infra/play_billing.dart';
import '../utils/nav_guard.dart';

/// H5 pages the app can open.
enum H5Page {
  vip,
  store,
  ludo,
  girlsParty,
  greedyGirl,
  rocketFly,
  partyBanners,
  roomEventsBanners,
  roomEvents,
  // GCloud shared-H5 games (Mr. Wrong, 2026-12-11): Chess, Ludo and
  // Uno lobbies + boards run on the live GCloud API + the shared
  // darkvibex-h5 bucket — the same pages Tinni/Native use.
  chessLobby,
  chess,
  ludoLobby,
  unoLobby,
  uno,
}

/// Resolves an [H5Page] to its backend URL.
///
/// The base address is kept encoded so it never appears as readable text
/// in the app. It decodes to the public content base at runtime.
class H5Urls {
  const H5Urls._();

  // Version-based cache (2026-12-13 perf): pages load with ?v=<this>
  // instead of a fresh timestamp, so the WebView cache serves repeat
  // opens instantly. Bump this when H5 pages change.
  static const String h5Version = '2026-12-13-1';

  static String get base => decodeHidden(kHiddenAssetBaseFragments);

  /// Live GCloud game API (Cloud Run, public) + shared H5 bucket.
  /// The Chess/Ludo/Uno pages call this API directly — they take
  /// `?api=` (verified live 2026-12-11: chess/ludo/uno + tasks 200).
  static const String gcloudApiBase =
      'https://h5-games-api-707253591834.us-central1.run.app';

  /// One shared H5 bucket for VybeD, Tinni and Native (public).
  static const String gcloudH5Base =
      'https://storage.googleapis.com/darkvibex-h5';

  /// Pages that load from the public shared-H5 bucket (GCloud) with
  /// `?api=` = the live GCloud API — never through the signed-URL
  /// (R2) path. The banner pages are the exception: they take
  /// `?api=` = the Worker origin (their /api/banners lives there).
  static bool isGCloudPage(H5Page page) {
    return switch (page) {
      H5Page.chessLobby ||
      H5Page.chess ||
      H5Page.ludoLobby ||
      H5Page.ludo ||
      H5Page.unoLobby ||
      H5Page.uno => true,
      _ => false,
    };
  }

  /// R2 key of the page (no leading slash). The app mints a signed URL
  /// for this key before loading the page — the link is never hardcoded.
  static String keyFor(H5Page page) {
    return switch (page) {
      H5Page.vip => 'vip/vip.html',
      H5Page.store => 'store/store.html',
      H5Page.ludo => 'ludo.html',
      H5Page.girlsParty => 'girls-party.html',
      H5Page.greedyGirl => 'greedy-girl.html',
      H5Page.rocketFly => 'rocket-fly.html',
      H5Page.partyBanners => 'party-banners.html',
      H5Page.roomEventsBanners => 'room-events-banners.html',
      H5Page.roomEvents => 'room-events.html',
      H5Page.chessLobby => 'chess-lobby.html',
      H5Page.chess => 'chess.html',
      H5Page.ludoLobby => 'ludo-lobby.html',
      H5Page.unoLobby => 'uno-lobby.html',
      H5Page.uno => 'uno.html',
    };
  }

  static String urlFor(H5Page page) {
    // Party banners + room events pages live in the public
    // shared-H5 bucket (GCloud), not R2 — they have their own base,
    // so they never go through the signed-URL path (Mr. Wrong,
    // 2026-12-10: the whole Party banner area is H5 now; room
    // events banners too). The GCloud game pages (Chess/Ludo/Uno,
    // 2026-12-11) live in the same bucket.
    if (page == H5Page.partyBanners ||
        page == H5Page.roomEventsBanners ||
        page == H5Page.roomEvents ||
        isGCloudPage(page)) {
      return '$gcloudH5Base/${keyFor(page)}?v=$h5Version';
    }
    final String b = base;
    final String path = switch (page) {
      H5Page.vip => '/vip/vip.html',
      H5Page.store => '/store/store.html',
      H5Page.girlsParty => '/girls-party.html',
      H5Page.greedyGirl => '/greedy-girl.html',
      H5Page.rocketFly => '/rocket-fly.html',
      // Unreachable (early return above) — kept for exhaustiveness.
      H5Page.partyBanners => '/party-banners.html',
      H5Page.roomEventsBanners => '/room-events-banners.html',
      H5Page.roomEvents => '/room-events.html',
      H5Page.ludo => '/ludo.html',
      H5Page.chessLobby => '/chess-lobby.html',
      H5Page.chess => '/chess.html',
      H5Page.ludoLobby => '/ludo-lobby.html',
      H5Page.unoLobby => '/uno-lobby.html',
      H5Page.uno => '/uno.html',
    };
    // Version-based URL (2026-12-13 perf): same URL every open, so the
    // WebView cache works; bump h5Version when the page changes.
    return '$b$path?v=$h5Version';
  }

  static String titleFor(H5Page page) {
    return switch (page) {
      H5Page.vip => 'VIP',
      H5Page.store => 'Store',
      H5Page.ludo => 'Ludo',
      H5Page.girlsParty => 'Girls Party',
      H5Page.greedyGirl => 'Greedy Girl',
      H5Page.rocketFly => 'Rocket',
      H5Page.partyBanners => 'Party',
      H5Page.roomEventsBanners => 'Events',
      H5Page.roomEvents => 'Events',
      H5Page.chessLobby => 'Chess',
      H5Page.chess => 'Chess',
      H5Page.ludoLobby => 'Ludo',
      H5Page.unoLobby => 'Uno',
      H5Page.uno => 'Uno',
    };
  }
}

/// A bare H5 WebView (no Scaffold/AppBar) for embedding in an overlay,
/// e.g. a game panel over the live room. The full-screen route below
/// reuses the same widget.
///
/// When [state] is given and the page is the Store, the page gets a
/// `DvxStore` JS bridge so its buttons really buy / equip / send / show
/// the bag through the app's backend (the H5 page never sees the backend
/// address or the session itself). The bridge answers through
/// `window.__dvxStoreResult({...})` in the page.
///
/// When the page is partyBanners or ludo, the page gets a `DvxBanners`
/// JS bridge instead: banner taps arrive as raw JSON through
/// [onBannersMessage] and the caller routes them to the native pages
/// (same as the old native carousel did). The Ludo board shows the
/// cross-room top banner too — its Confirm tap arrives here as
/// `{action:'open', target:'room', roomId}`.
class H5WebView extends StatefulWidget {
  const H5WebView({
    super.key,
    required this.page,
    this.onLoadError,
    this.state,
    this.onContentTop,
    this.queryParams,
    this.onBannersMessage,
    this.onEventBannersMessage,
  });

  final H5Page page;
  final VoidCallback? onLoadError;
  final AppState? state;

  /// Extra query params for the page (e.g. rocket level for rocket-fly).
  final Map<String, String>? queryParams;

  /// Raw JSON from the `DvxBanners` JS channel (party banners + Ludo
  /// board): `{action:'open', target:...}` / `{action:'openUrl', url}`.
  final ValueChanged<String>? onBannersMessage;

  /// Raw JSON from the `DvxEventBanners` JS channel (room events
  /// banners page + events page): `{action:'open', target:...,
  /// eventPage:...}` / `{action:'openUrl', url}` /
  /// `{action:'close'}` (events page close button).
  final ValueChanged<String>? onEventBannersMessage;

  /// Reports the top edge (px from the WebView top) of the page's
  /// `.topbar` once the page lays out. The game overlay uses it to park
  /// its close (X) button just above the game content — the game is
  /// bottom-anchored inside the WebView, so the overlay top is far above
  /// the game on tall phones. Null = caller does not need it.
  final ValueChanged<double>? onContentTop;

  @override
  State<H5WebView> createState() => H5WebViewState();
}

class H5WebViewState extends State<H5WebView> {
  // WebView warm-up (2026-12-13 perf): creating one throwaway
  // controller early starts the WebView engine, so the first game
  // page opens without the engine-start delay.
  static WebViewController? _warmedController;
  static void warmUp() {
    if (_warmedController != null) return;
    try {
      _warmedController = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted);
      unawaited(_warmedController!.loadRequest(Uri.parse('about:blank')));
    } catch (_) {
      _warmedController = null;
    }
  }

  // Nullable: WebViewController() throws when no WebView platform is
  // registered (flutter test, or a device without a WebView). When it
  // is null, build() renders nothing and onLoadError has already told
  // the caller to show its fallback (Party page: native carousel).
  WebViewController? _controller;
  bool _failed = false;
  int _loadAttempts = 0;

  // One Time Offer bridge (Ludo lobby, 2026-12-12): the page calls
  // window.VybeD.buyOffer / offerComplete; results return through
  // window.__vybeDOfferResult. The app never credits anything — it
  // only runs Play Billing and hands the purchase token to the page,
  // which asks the server to verify + credit. No Play product yet =>
  // honest offer_error/unavailable, never a fake purchase.
  PlayBillingService? _offerBilling;
  StreamSubscription<List<PurchaseDetails>>? _offerSub;
  final Map<String, PurchaseDetails> _offerPurchases =
      <String, PurchaseDetails>{};
  bool get _isOfferPage =>
      widget.page == H5Page.ludoLobby || widget.page == H5Page.ludo;

  @override
  void initState() {
    super.initState();
    // WebViewController() throws an assertion when no WebView platform
    // is registered. Create it in a helper that returns null instead.
    final WebViewController? controller = _tryCreateController();
    if (controller == null) {
      _failed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onLoadError?.call();
      });
      return;
    }
    _controller = controller;
    if (widget.page == H5Page.store && widget.state != null) {
      controller.addJavaScriptChannel(
        'DvxStore',
        onMessageReceived: (JavaScriptMessage message) {
          _handleStoreMessage(message.message);
        },
      );
    }
    if (widget.page == H5Page.partyBanners ||
        widget.page == H5Page.ludo) {
      controller.addJavaScriptChannel(
        'DvxBanners',
        onMessageReceived: (JavaScriptMessage message) {
          widget.onBannersMessage?.call(message.message);
        },
      );
    }
    if (widget.page == H5Page.roomEventsBanners ||
        widget.page == H5Page.roomEvents) {
      controller.addJavaScriptChannel(
        'DvxEventBanners',
        onMessageReceived: (JavaScriptMessage message) {
          widget.onEventBannersMessage?.call(message.message);
        },
      );
    }
    if ((widget.page == H5Page.girlsParty ||
            widget.page == H5Page.greedyGirl) &&
        widget.state != null) {
      final platformController = controller.platform;
      if (platformController is AndroidWebViewController) {
        unawaited(platformController.setMediaPlaybackRequiresUserGesture(false));
      }
      controller.addJavaScriptChannel(
        'a',
        onMessageReceived: (JavaScriptMessage message) {
          _handleGameMessage(message.message);
        },
      );
    }
    if (_isOfferPage) {
      controller.addJavaScriptChannel(
        'DvxOffer',
        onMessageReceived: (JavaScriptMessage message) {
          unawaited(_handleOfferMessage(message.message));
        },
      );
      _startOfferBridge();
    }
    unawaited(_loadPage());
  }

  void _startOfferBridge() {
    final PlayBillingService billing = PlayBillingService();
    _offerBilling = billing;
    _offerSub = billing.purchaseStream.listen(
      (List<PurchaseDetails> purchases) {
        for (final PurchaseDetails purchase in purchases) {
          if (purchase.productID != PlayBillingService.offerProductId) {
            continue;
          }
          final String orderId = purchase.purchaseID ?? '';
          if (orderId.isNotEmpty) _offerPurchases[orderId] = purchase;
          switch (purchase.status) {
            case PurchaseStatus.purchased:
            case PurchaseStatus.restored:
              _offerResult(<String, dynamic>{
                'type': 'offer_purchase',
                'purchase_token':
                    purchase.verificationData.serverVerificationData,
                'product_id': purchase.productID,
                'order_id': orderId,
              });
            case PurchaseStatus.canceled:
              _offerResult(<String, dynamic>{
                'type': 'offer_error',
                'code': 'cancelled',
              });
            case PurchaseStatus.pending:
              _offerResult(<String, dynamic>{
                'type': 'offer_error',
                'code': 'pending',
              });
            case PurchaseStatus.error:
              _offerResult(<String, dynamic>{
                'type': 'offer_error',
                'code': 'unavailable',
              });
          }
        }
      },
      onError: (_) {},
    );
    // Replay an unfinished purchase (bought, app closed before the
    // server verified) so it still reaches the server; the server
    // dedupes by order id + idempotency key.
    unawaited(billing.restore());
  }

  void _offerResult(Map<String, dynamic> result) {
    final WebViewController? controller = _controller;
    if (!mounted || controller == null) return;
    final String payload = jsonEncode(result);
    unawaited(controller.runJavaScript(
      'window.__vybeDOfferResult && window.__vybeDOfferResult($payload);',
    ));
  }

  Future<void> _handleOfferMessage(String raw) async {
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final String action = (msg['action'] ?? '').toString();
    if (action == 'buy') {
      final bool started = await (_offerBilling?.buyOffer() ??
          Future<bool>.value(false));
      if (!started) {
        _offerResult(<String, dynamic>{
          'type': 'offer_error',
          'code': 'unavailable',
        });
      }
    } else if (action == 'complete') {
      // Server credited everything; acknowledge the non-consumable.
      final PurchaseDetails? purchase =
          _offerPurchases[(msg['order_id'] ?? '').toString()];
      if (purchase != null) {
        await _offerBilling?.complete(purchase);
      }
    }
  }

  /// Builds the WebView controller. Returns null when no WebView
  /// platform is registered (flutter test, or a device without a
  /// WebView) — WebViewController() throws an assertion there.
  WebViewController? _tryCreateController() {
    try {
      return WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(Colors.transparent)
        ..setNavigationDelegate(
          NavigationDelegate(
            onPageFinished: (_) {
              if (_isOfferPage) {
                unawaited(_controller?.runJavaScript(
                  'window.VybeD = window.VybeD || {'
                  'buyOffer: function(p) { DvxOffer.postMessage('
                  'JSON.stringify({action: "buy", product_id: p})); },'
                  'offerComplete: function(o) { DvxOffer.postMessage('
                  'JSON.stringify({action: "complete", order_id: o})); }'
                  '};',
                ));
              }
              unawaited(_reportContentTop());
              // Layout settles once images/fonts arrive — measure again
              // so the reported top is the final one.
              Future<void>.delayed(const Duration(milliseconds: 800), () {
                if (mounted) unawaited(_reportContentTop());
              });
            },
            onWebResourceError: (WebResourceError error) {
              if (error.isForMainFrame != true || _failed) return;
              // The signed URL may have expired (120s window on a slow
              // network) — mint a fresh one and retry before failing.
              if (_loadAttempts < 3) {
                unawaited(_loadPage());
              } else {
                _failed = true;
                widget.onLoadError?.call();
              }
            },
          ),
        );
    } catch (_) {
      return null;
    }
  }

  /// Loads the page through a freshly minted signed URL (random one-time
  /// path, 120s expiry, tied to the logged-in user). If minting fails or
  /// the load fails, mints a fresh URL and retries — up to 3 attempts —
  /// before reporting the error.
  Future<void> _loadPage() async {
    final WebViewController? controller = _controller;
    if (controller == null) return;
    _loadAttempts++;
    if (widget.page == H5Page.partyBanners ||
        widget.page == H5Page.roomEventsBanners ||
        widget.page == H5Page.roomEvents ||
        H5Urls.isGCloudPage(widget.page)) {
      // Party banners + room events pages live in the public
      // shared-H5 bucket (GCloud), not R2 — no signed URL. The
      // carousel takes ?api= (Worker origin) so its /api/banners
      // fetch works cross-origin (the Worker allows CORS *), plus
      // ?token= like every other H5 page. The events page renders
      // from its URL params (?event=&name=&img=) and ignores these.
      //
      // The GCloud game pages (Chess/Ludo/Uno, 2026-12-11) live in
      // the same bucket but take ?api= = the live GCloud API base
      // (their game calls go there, not to the Worker), plus ?room=
      // ?user= ?token= from the caller / logged-in state. The pages
      // show an honest "Room se kholo" state without a room — never
      // a fake game — so callers must always pass a room.
      final bool isGame = H5Urls.isGCloudPage(widget.page);
      final String? token = BackendApi.sessionToken;
      final Map<String, String> extra = <String, String>{
        ...?widget.queryParams,
      };
      // The game pages identify the player from ?user= / ?name=;
      // fill them from the logged-in state when the caller did not
      // pass them (the pages fall back to a guest id otherwise).
      final AppState? state = widget.state;
      if (isGame && state != null) {
        if (!extra.containsKey('user') && state.userId.trim().isNotEmpty) {
          extra['user'] = state.userId.trim();
        }
        if (!extra.containsKey('name') &&
            state.displayName.trim().isNotEmpty) {
          extra['name'] = state.displayName.trim();
        }
      }
      final Uri url = Uri.parse(
        '${H5Urls.gcloudH5Base}/${H5Urls.keyFor(widget.page)}',
      ).replace(queryParameters: <String, String>{
        if (token != null && token.trim().isNotEmpty)
          'token': token.trim(),
        'api': isGame ? H5Urls.gcloudApiBase : BackendApi.origin,
        'v': H5Urls.h5Version,
        ...extra,
        // H5 fail-closed rule (2026-12-12): missing/invalid ?app= par
        // page koi request nahi bhejta. App hamesha apna sahi app
        // bhejta hai, caller override nahi kar sakta.
        'app': BackendApi.appId,
      });
      controller.loadRequest(url);
      return;
    }
    final String? signed =
        await const BackendApi().signH5Page(key: H5Urls.keyFor(widget.page));
    if (!mounted) return;
    if (signed == null || signed.isEmpty) {
      if (_loadAttempts < 3) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (mounted) unawaited(_loadPage());
      } else if (!_failed) {
        _failed = true;
        widget.onLoadError?.call();
      }
      return;
    }
    final String? token = BackendApi.sessionToken;
    final Uri signedUri = Uri.parse(signed);
    final Uri url = signedUri.replace(queryParameters: <String, String>{
      ...signedUri.queryParameters,
      if (token != null && token.trim().isNotEmpty)
        'token': token.trim(),
      'v': H5Urls.h5Version,
      ...?widget.queryParams,
      'app': BackendApi.appId,
    });
    controller.loadRequest(url);
  }

  /// Measures the page's `.topbar` top edge and reports it to
  /// [H5WebView.onContentTop] (game overlay X placement). -1 = no topbar.
  Future<void> _reportContentTop() async {
    final callback = widget.onContentTop;
    final WebViewController? controller = _controller;
    if (callback == null || controller == null) return;
    try {
      final result = await controller.runJavaScriptReturningResult(
        "(function(){var el=document.querySelector('.topbar');"
        "return el?el.getBoundingClientRect().top:-1;})()",
      );
      final top = (result as num?)?.toDouble();
      if (mounted && top != null) callback(top);
    } catch (_) {
      // Measurement is best-effort; the caller falls back to the top.
    }
  }

  @override
  void dispose() {
    unawaited(_offerSub?.cancel() ?? Future<void>.value());
    _offerBilling?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(H5WebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The controller is created once in initState, so when the overlay
    // switches games (e.g. Greedy Girl -> Girls Party) the WebView must
    // reload — otherwise the old page (and its video) stays on screen
    // under the new title (Vinay, 2026-12-03: Girls Party showed a
    // black broken video player instead of the game).
    if (oldWidget.page != widget.page) {
      _failed = false;
      _loadAttempts = 0;
      widget.onContentTop?.call(-1);
      unawaited(_loadPage());
    }
  }

  void _storeResult(Map<String, dynamic> result) {
    final WebViewController? controller = _controller;
    if (!mounted || controller == null) return;
    final String payload = jsonEncode(result);
    controller.runJavaScript('window.__dvxStoreResult && window.__dvxStoreResult($payload);');
  }

  /// Push a live event into the page (Mr. Wrong, 2026-12-05). The page
  /// defines window.__dvxLiveEvent to handle it; if it does not, the
  /// call is a no-op. Used for game results on the game channel.
  void pushLiveEvent(Map<String, dynamic> event) {
    final WebViewController? controller = _controller;
    if (!mounted || controller == null) return;
    final String payload = jsonEncode(event);
    unawaited(
      controller.runJavaScript(
        'window.__dvxLiveEvent && window.__dvxLiveEvent($payload);',
      ),
    );
  }

  Future<void> _handleStoreMessage(String raw) async {
    final AppState? state = widget.state;
    if (state == null) return;
    late final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final String req = (msg['req'] ?? '').toString();
    final String action = (msg['action'] ?? '').toString();
    final String itemId = (msg['item_id'] ?? '').toString();
    final String itemName = (msg['item_name'] ?? '').toString();
    try {
      switch (action) {
        case 'balance':
          await state.refreshWallet(notify: false);
          _storeResult(<String, dynamic>{'req': req, 'ok': true, 'coins': state.coins});
        case 'bag':
          final Map<String, dynamic>? res =
              await state.backend.cosmetics(userId: state.userId);
          final List<dynamic> owned = (res?['owned'] as List<dynamic>?) ?? <dynamic>[];
          _storeResult(<String, dynamic>{'req': req, 'ok': true, 'owned': owned});
        case 'unequip':
          if (itemId.isEmpty) {
            _storeResult(<String, dynamic>{'req': req, 'ok': false, 'error': 'no_item'});
            return;
          }
          final Map<String, dynamic>? removed = await state.backend.unequipCosmetic(
            userId: state.userId,
            itemId: itemId,
          );
          await state.refreshCosmetics(notify: false);
          _storeResult(<String, dynamic>{
            'req': req,
            'ok': removed?['ok'] == true,
            'error': removed?['ok'] == true ? null : (removed?['error'] ?? 'failed').toString(),
            'coins': state.coins,
            'name': itemName,
          });
        case 'purchase':
          if (itemId.isEmpty) {
            _storeResult(<String, dynamic>{'req': req, 'ok': false, 'error': 'no_item'});
            return;
          }
          final Map<String, dynamic>? bought = await state.backend.purchaseCosmetic(
            userId: state.userId,
            itemId: itemId,
          );
          if (bought?['ok'] == true) {
            await state.backend.equipCosmetic(userId: state.userId, itemId: itemId);
            await state.refreshWallet(notify: false);
            await state.refreshCosmetics(notify: false);
            _storeResult(<String, dynamic>{
              'req': req,
              'ok': true,
              'coins': state.coins,
              'name': itemName,
            });
          } else {
            final String error = (bought?['error'] ?? 'failed').toString();
            if (error == 'already_owned') {
              final Map<String, dynamic>? equipped = await state.backend.equipCosmetic(
                userId: state.userId,
                itemId: itemId,
              );
              await state.refreshCosmetics(notify: false);
              _storeResult(<String, dynamic>{
                'req': req,
                'ok': equipped?['ok'] == true,
                'error': equipped?['ok'] == true ? null : 'equip_failed',
                'already_owned': true,
                'coins': state.coins,
                'name': itemName,
              });
            } else {
              _storeResult(<String, dynamic>{
                'req': req,
                'ok': false,
                'error': error,
                'required_level': bought?['required_level'],
                'coins': state.coins,
                'name': itemName,
              });
            }
          }
        case 'send':
          if (itemId.isEmpty) {
            _storeResult(<String, dynamic>{'req': req, 'ok': false, 'error': 'no_item'});
            return;
          }
          final String? recipient = await _askStoreRecipient(itemName);
          if (recipient == null || recipient.isEmpty || !mounted) return;
          if (recipient == state.userId || recipient == state.customVipId) {
            _storeResult(<String, dynamic>{'req': req, 'ok': false, 'error': 'self_recipient'});
            return;
          }
          final bool confirm = await _confirmStoreSend(itemName, recipient);
          if (!confirm || !mounted) return;
          final Map<String, dynamic>? sent = await state.backend.purchaseCosmetic(
            userId: state.userId,
            itemId: itemId,
            recipientUserId: recipient,
          );
          await state.refreshWallet(notify: false);
          _storeResult(<String, dynamic>{
            'req': req,
            'ok': sent?['ok'] == true,
            'error': sent?['ok'] == true ? null : (sent?['error'] ?? 'failed').toString(),
            'required_level': sent?['required_level'],
            'coins': state.coins,
            'recipient': recipient,
            'name': itemName,
          });
      }
    } catch (_) {
      _storeResult(<String, dynamic>{'req': req, 'ok': false, 'error': 'failed'});
    }
  }

  void _gameResult(Map<String, dynamic> result) {
    final WebViewController? controller = _controller;
    if (!mounted || controller == null) return;
    final String payload = jsonEncode(result);
    controller.runJavaScript(
      'window.__dvxGameResult && window.__dvxGameResult($payload);',
    );
  }

  Future<void> _handleGameMessage(String raw) async {
    final AppState? state = widget.state;
    if (state == null || !state.isAuthenticated || !state.backendConnected ||
        state.userId.trim().isEmpty) {
      _gameResult(<String, dynamic>{'ok': false, 'error': 'login_required'});
      return;
    }
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      _gameResult(<String, dynamic>{'ok': false, 'error': 'invalid_request'});
      return;
    }
    final String req = (msg['req'] ?? '').toString();
    final String action = (msg['action'] ?? '').toString();
    if (req.isEmpty || req.length > 80) {
      _gameResult(<String, dynamic>{'req': req, 'ok': false, 'error': 'invalid_request'});
      return;
    }
    final bool girls = widget.page == H5Page.girlsParty;
    final bool greedy = widget.page == H5Page.greedyGirl;
    if (!girls && !greedy) return;
    try {
      Map<String, dynamic>? result;
      switch (action) {
        case 'balance':
          await state.refreshWallet(notify: false);
          result = <String, dynamic>{'ok': true, 'coins': state.coins};
          break;
        case 'round':
          result = girls
              ? await state.backend.fruitPartyRound()
              : await state.backend.greedyGirlRound();
          break;
        case 'my_bets':
          result = girls
              ? await state.backend.fruitPartyMyBets()
              : await state.backend.greedyGirlMyBets();
          break;
        case 'history':
          result = girls
              ? await state.backend.fruitPartyHistory()
              : await state.backend.greedyGirlHistory();
          break;
        case 'bet':
          final String key = (msg['key'] ?? '').toString();
          final int? amount = int.tryParse((msg['amount'] ?? '').toString());
          final String requestId = (msg['request_id'] ?? '').toString();
          const List<String> girlKeys = <String>[
            'lemon', 'raspberry', 'kiwi', 'plum',
            'banana', 'strawberry', 'watermelon', 'cherry',
          ];
          const List<String> foodKeys = <String>[
            'tomato', 'broccoli', 'cucumber', 'carrot',
            'hotdog', 'corn', 'lettuce', 'skewer',
          ];
          final List<String> validKeys = girls ? girlKeys : foodKeys;
          final int maxBet = girls ? 20000000 : 5000000;
          if (!validKeys.contains(key) || amount == null || amount <= 0 ||
              amount > maxBet || requestId.isEmpty || requestId.length > 80) {
            result = <String, dynamic>{'ok': false, 'error': 'invalid_bet'};
            break;
          }
          result = girls
              ? await state.backend.fruitPartyBet(
                  userId: state.userId,
                  fruitKey: key,
                  amount: amount,
                  requestId: requestId,
                )
              : await state.backend.greedyGirlBet(
                  userId: state.userId,
                  foodKey: key,
                  amount: amount,
                  requestId: requestId,
                );
          if (result?['ok'] == true) {
            await state.refreshWallet(notify: false);
            result = <String, dynamic>{...result!, 'coins': state.coins};
          }
          break;
        default:
          result = <String, dynamic>{'ok': false, 'error': 'unsupported_action'};
      }
      _gameResult(<String, dynamic>{
        'req': req,
        if (result != null) ...result,
        'ok': result != null && result['ok'] != false,
        if (result == null) 'error': 'server_unavailable',
      });
    } catch (_) {
      _gameResult(<String, dynamic>{'req': req, 'ok': false, 'error': 'request_failed'});
    }
  }

  Future<String?> _askStoreRecipient(String itemName) async {
    final TextEditingController controller = TextEditingController();
    final String? recipient = await NavGuard.showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Send $itemName'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(labelText: 'Recipient VybeD ID'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    controller.dispose();
    return recipient;
  }

  Future<bool> _confirmStoreSend(String itemName, String recipient) async {
    final bool? confirm = await NavGuard.showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm gift'),
        content: Text('Send $itemName to $recipient?'),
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
    return confirm == true;
  }

  @override
  Widget build(BuildContext context) {
    // No controller (no WebView platform) — render nothing; the
    // onLoadError already told the caller to show its fallback.
    final WebViewController? controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return WebViewWidget(controller: controller);
  }
}

/// A bare WebView that loads any URL. Generic infrastructure for opening a
/// web page by address — no page-specific logic, no JS bridge, no title.
/// Use it when a page lives entirely on the web (H5) and the app only has
/// to show it.
class GenericWebView extends StatefulWidget {
  const GenericWebView({
    super.key,
    required this.url,
    this.onLoadError,
  });

  final String url;
  final VoidCallback? onLoadError;

  @override
  State<GenericWebView> createState() => GenericWebViewState();
}

class GenericWebViewState extends State<GenericWebView> {
  late final WebViewController _controller;
  bool _failed = false;
  // Lamp page (Fix A2): show a spinner until the page finishes loading,
  // so the overlay is never a blank box while the H5 + SVGA load.
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (mounted && _loading) setState(() => _loading = false);
          },
          onWebResourceError: (WebResourceError error) {
            if (mounted && _loading) setState(() => _loading = false);
            if (error.isForMainFrame == true && !_failed) {
              _failed = true;
              widget.onLoadError?.call();
            }
          },
        ),
      );
    _controller.loadRequest(Uri.parse(widget.url));
  }

  @override
  void didUpdateWidget(GenericWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _failed = false;
      _loading = true;
      _controller.loadRequest(Uri.parse(widget.url));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        WebViewWidget(controller: _controller),
        if (_loading)
          Container(
            color: Colors.black.withValues(alpha: 0.35),
            child: const Center(
              child: CircularProgressIndicator(
                color: Color(0xFFFFD76A),
              ),
            ),
          ),
      ],
    );
  }
}

/// A full-screen WebView that opens one H5 page.
///
/// If the page fails to load, [onLoadError] fires so the caller can fall
/// back to the native screen (the bundled app version is kept as backup).
class H5WebViewScreen extends StatefulWidget {
  const H5WebViewScreen({
    super.key,
    required this.page,
    this.onLoadError,
    this.state,
    this.queryParams,
    this.onEventBannersMessage,
    this.onBannersMessage,
  });

  final H5Page page;
  final VoidCallback? onLoadError;
  final AppState? state;

  /// Extra query params for the page (passed through to [H5WebView]).
  final Map<String, String>? queryParams;

  /// Raw JSON from the `DvxBanners` JS channel (passed through to
  /// [H5WebView]; Ludo board banner Confirm arrives here).
  final ValueChanged<String>? onBannersMessage;

  /// Raw JSON from the `DvxEventBanners` JS channel (room events
  /// page only): `{action:'close'}` from the page's close button.
  final ValueChanged<String>? onEventBannersMessage;

  @override
  State<H5WebViewScreen> createState() => _H5WebViewScreenState();
}

class _H5WebViewScreenState extends State<H5WebViewScreen> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(H5Urls.titleFor(widget.page)),
      ),
      body: H5WebView(
        page: widget.page,
        onLoadError: widget.onLoadError,
        state: widget.state,
        queryParams: widget.queryParams,
        onEventBannersMessage: widget.onEventBannersMessage,
        onBannersMessage: widget.onBannersMessage,
      ),
    );
  }
}

// Gift + voice parity build lock.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('room Gift Box opens with recipient DPs and categories together', () {
    final source = File('lib/screens/room_screen.dart').readAsStringSync();

    final sendStart = source.indexOf('Future<void> _sendGift() async');
    final sendEnd =
        source.indexOf('Future<void> _sendInlineMessage', sendStart);
    expect(sendStart, greaterThanOrEqualTo(0));
    expect(sendEnd, greaterThan(sendStart));
    final sendBlock = source.substring(sendStart, sendEnd);
    expect(sendBlock, contains("await _sendGiftToSeatUser('')"));
    expect(sendBlock, isNot(contains('_chooseGiftReceiver')));

    final pickerStart =
        source.indexOf('Future<void> _sendGiftToSeatUser(String receiverId)');
    final pickerEnd =
        source.indexOf('Future<void> _showSeatMemberProfile', pickerStart);
    expect(pickerStart, greaterThanOrEqualTo(0));
    expect(pickerEnd, greaterThan(pickerStart));
    final picker = source.substring(pickerStart, pickerEnd);

    // (2026-12-10 retest fix) the receiver selection lives on the State now,
    // so a sheet rebuild cannot reset it; each open re-seeds it from the
    // tapped receiver.
    expect(source, contains('final Set<String> selectedReceiverIds = <String>{};'));
    expect(
      picker,
      contains('receiverId.trim().isEmpty ? <String>{} : <String>{receiverId}'),
    );
    expect(picker, contains("for (final category in const ["));
    expect(picker, contains("Key('room-gift-category-' + category)"));
    expect(picker, contains('for (final person in recipients)'));
    expect(picker, contains("Key('room-gift-total-coins')"));
    expect(picker, contains("Key('room-gift-send-button')"));
    // Speed (2026-12-17): box network wait nahi karta — catalog
    // cache se turant, wallet/members background refresh.
    expect(picker, contains('_giftCatalogCache'));
    expect(picker, contains('unawaited(() async {'));
    expect(
      picker,
      contains("await widget.state.backend.roomMembers(roomId: widget.room.id)"),
      reason: 'Gift Box must fetch the live member list from the server',
    );
    expect(picker, contains("'avatar_key': widget.state.avatarKey"));
    expect(
      picker,
      contains("MediaQuery.sizeOf(sheetContext).height * .58"),
      reason: 'Gift Box panel should be shorter to leave more room for the room',
    );
    expect(picker, contains('height: 79,'));
    expect(picker, contains('crossAxisCount: 5'));
    expect(picker, contains('crossAxisSpacing: 2'));
    expect(picker, contains('mainAxisSpacing: 5'));
    expect(picker, contains('childAspectRatio: .72'));
    expect(picker, contains('width: 36,\n                                                  height: 36,'));
    expect(picker, contains('fontSize: 9,\n                                          height: 1.05,'));

    final categoryRow = picker.indexOf("for (final category in const [");
    final recipientRow = picker.indexOf('for (final person in recipients)');
    expect(categoryRow, greaterThanOrEqualTo(0));
    expect(recipientRow, greaterThan(categoryRow));

    // Jeevant overlay (2026-12-18): bada gift seat tile ke andar
    // nahi, screen overlay me har receiver copy ke saath.
    expect(source, contains('for (final effect in _giftEffects)'));
    expect(source, contains('_buildSeatGiftImpactEffect'));
    expect(source, contains('_giftFlightTargetOffset'));
    expect(source, contains('speakingLevelsListenable'));
    expect(source, contains('_LiveMicWaves'));
    expect(source, contains('_LiveMicWavePainter'));
    expect(source, contains('required this.diameter'));
    expect(source, contains('final baseRadius = avatarDiameter / 2'));
    expect(source, contains('canvas.drawCircle(center, radius, wavePaint)'));
    expect(source, contains('left: -(compactSeats ? 9.0 : 12.0)'));
    expect(source, contains('top: -(compactSeats ? 9.0 : 12.0)'));
  });


  test('room gift events are polled and played once for remote members', () {
    final source = File('lib/screens/room_screen.dart').readAsStringSync();
    final backend = File('lib/infra/backend_api.dart').readAsStringSync();
    expect(backend, contains('roomGiftEvents('));
    expect(backend, contains('/gift-events?after='));
    expect(backend, contains('eventId ='));
    expect(source, contains('unawaited(_loadRoomGiftEvents())'));
    expect(source, contains('event[\'sender_user_id\']?.toString() == widget.state.userId'));
    expect(source, contains('_seenGiftEventIds.add(eventId)'));
    expect(source, isNot(contains('_giftPlaybackQueue'))); // jeevant parallel, no queue
    expect(source, contains('senderName: senderName'));
    expect(source, contains('required String videoKey'));
  });

  test('gift events use LiveKit reliable room-wide data delivery', () {
    final rtc = File('lib/infra/livekit_rtc.dart').readAsStringSync();
    final room = File('lib/screens/room_screen.dart').readAsStringSync();
    expect(rtc, contains('publishGiftEvent('));
    expect(rtc, contains("topic: 'gift'"));
    expect(rtc, contains('publishData('));
    expect(rtc, contains('reliable: true'));
    expect(rtc, contains('DataReceivedEvent'));
    expect(rtc, contains('LiveKitGiftEvent'));
    expect(room, contains('_rtcGiftSubscription'));
    expect(room, contains('_handleLiveGiftEvent('));
    expect(room, contains('senderIdentity: event.senderIdentity'));
    expect(room, contains('eventId: eventId'));
    expect(room, contains("candidate['sender_user_id']?.toString() == senderIdentity"));
  });

  test('gift sender sees their own gift immediately without duplicate polling playback', () {
    final source = File('lib/screens/room_screen.dart').readAsStringSync();
    final sendStart = source.indexOf('Future<bool> _sendGiftByDefinition');
    final sendEnd = source.indexOf('Future<void> ', sendStart + 20);
    final sendFlow = source.substring(sendStart, sendEnd);
    expect(sendFlow, contains('_seenGiftEventIds.add(committedEventId)'));
    expect(sendFlow, contains('unawaited(_playGiftVideo(displayGift, receiverId: receiverId, videoKey: videoKey));'));
    expect(sendFlow, contains('unawaited(_playGiftGlb(displayGift, receiverId: receiverId, glbKey: glbKey));'));
    expect(
      sendFlow,
      contains('_playGiftEffect(\n            displayGift,\n            receiverId: receiverId,\n            senderId: widget.state.userId,\n          );'),
    );
    expect(sendFlow, contains('sendRoomMessage('));
    expect(source, contains("if (event['sender_user_id']?.toString() == widget.state.userId) continue;"));
  });

  test('all voice surfaces use LiveKit and retain speaker controls', () {
    final party = File('lib/screens/room_screen.dart').readAsStringSync();
    final direct = File('lib/screens/direct_call_screen.dart').readAsStringSync();
    final game = File('lib/screens/game_room_screen.dart').readAsStringSync();
    expect(party, contains("channelType: 'party'"));
    expect(direct, contains("channelType: 'call'"));
    expect(game, contains("channelType: 'game'"));
    expect(party, contains('setSpeakerphoneOn(next)'));
    expect(direct, contains('setSpeakerphoneOn(next)'));
    expect(game, contains('setSpeakerphoneOn(next)'));
    expect(party, isNot(contains('AgoraRtcAdapter')));
    expect(direct, isNot(contains('AgoraRtcAdapter')));
    expect(game, isNot(contains('AgoraRtcAdapter')));
    expect(party, contains('LiveKitRtcAdapter'));
    final factory = File('lib/infra/voice_factory.dart').readAsStringSync();
    expect(factory, contains('LiveKitRtcAdapter'));
    expect(factory, isNot(contains('AgoraRtcAdapter')));
  });

  test('LiveKit speaking levels use active speakers', () {
    final source = File('lib/infra/livekit_rtc.dart').readAsStringSync();
    expect(source, contains('room.activeSpeakers'));
    expect(source, contains('next[identity] = 0.6'));
    expect(source, contains('speakingLevelsListenable'));
  });

  test('glass gift send shows the 3D image flying, not the emoji', () {
    // Glass gifts (Vinay, 2026-11-22): when a gift is sent, the thing
    // that flies to the receiver's seat IS the 3D glass image
    // (asset_key), not the emoji. No emoji fallback (Vinay, 2026-12-07:
    // "Emoji mat laga") — a gift without an image shows empty.
    final room = File('lib/screens/room_screen.dart').readAsStringSync();
    final start = room.indexOf('Widget _buildSeatGiftImpactEffect');
    final end = room.indexOf('Color get _seatThemeAccent', start);
    expect(start, greaterThanOrEqualTo(0));
    expect(end, greaterThan(start));
    final effect = room.substring(start, end);
    expect(effect, contains("gift['asset_key']"));
    expect(effect, contains('GiftMediaPreview('));
    expect(effect, contains('assetKey: assetKey'));
    expect(effect, contains('fit: BoxFit.contain'));
    // No emoji fallback (Vinay, 2026-12-07): emoji hamesha khali,
    // kabhi render nahi hota — never a Text(emoji). Photo na ho to
    // designed fallback dikhta hai. Lucky final 2026-12-19:
    // chaudai karib 1/4, bada gift 62%, peeche yellow parda nahi.
    expect(effect, contains("const emoji = '';"));
    expect(effect, isNot(contains("gift['emoji']")));
    expect(effect, isNot(contains('Text(emoji')));
    expect(effect, contains('JeevantGiftFallback('));
    expect(effect, contains('(isLuckyGift ? .25 : .62)'));
    expect(effect, isNot(contains('0x66FFD45A')));

    // The DM gift picker shows the same 3D image, not just the emoji.
    final dm = File('lib/screens/conversation_screen.dart').readAsStringSync();
    expect(dm, contains("import '../widgets/gift_media_preview.dart';"));
    expect(dm, contains('GiftMediaPreview('));
    expect(dm, contains("gift['asset_key']"));
  });

  test('one gift sent to many users splits from the centre to every DP', () {
    // Split send (Vinay, 2026-11-22): one gift sent in a single go to
    // N users shows as ONE gift in the screen centre, then splits into
    // one copy per receiver, each flying to that receiver's DP. The
    // same holds for a combo re-send of the same batch.
    final room = File('lib/screens/room_screen.dart').readAsStringSync();

    // The effect tracks a SET of receivers per parallel gift entry,
    // not one receiver, and renders one copy per receiver.
    expect(room, contains("'receiver_ids': ids"));
    expect(room, contains("(effect['receiver_ids'] as Set<String>)"));
    expect(room, contains('for (final effect in _giftEffects)'));

    // _playGiftEffect takes all receiver ids + the sender, and
    // coalesces the other copies of the same batch (same gift, same
    // sender, within 600ms) into the effect already playing instead of
    // restarting it.
    final playStart = room.indexOf('void _playGiftEffect(');
    final playEnd = room.indexOf('// Top banner slide', playStart);
    expect(playStart, greaterThanOrEqualTo(0));
    expect(playEnd, greaterThan(playStart));
    final play = room.substring(playStart, playEnd);
    expect(play, contains('List<String>? receiverIds'));
    expect(play, contains('String? senderId'));
    expect(play, contains("(entry['receiver_ids'] as Set<String>).addAll(ids)"));
    expect(play, contains('inMilliseconds < 600'));
    expect(play, contains("e['sender_id'] == senderId"));

    // Bulk sends suppress the per-recipient effect and play ONE split
    // effect for the whole batch (gift box + combo button). Fast combo
    // (Mr. Wrong, 2026-12-07): the sends go out silent + batchMode
    // (playEffect: false — no per-recipient effect, no per-send
    // snackbar/ranking), and the caller plays one split effect for
    // the whole batch afterwards.
    expect(room, contains('playEffect: false,'));
    expect(room, isNot(contains('playEffect: !isFlyGift')));
    expect(room, contains('receiverIds: recipientIds'));
    expect(room, contains('bool playEffect = true'));
  });

  test('a Lucky gift win is announced to the sender and to the room', () {
    // Lucky win (Vinay, 2026-11-22): a Lucky gift may win the sender a
    // multiple of the gift cost in in-app coins. The sender sees the win
    // in their send snackbar and the room chat message; everyone else
    // sees a win banner when the gift plays. The win never inflates the
    // Rocket total or ranking — those follow the gift cost only.
    final room = File('lib/screens/room_screen.dart').readAsStringSync();

    // The sender reads the win from the send response.
    final sendStart = room.indexOf('Future<bool> _sendGiftByDefinition(');
    final sendEnd = room.indexOf('void _startGiftComboTimer', sendStart);
    expect(sendStart, greaterThanOrEqualTo(0));
    expect(sendEnd, greaterThan(sendStart));
    final send = room.substring(sendStart, sendEnd);
    expect(send, contains("result?['lucky_multiplier']"));
    expect(send, contains("result?['lucky_win_coins']"));
    // The room chat message carries the win, so the whole room sees it.
    expect(send, contains('Lucky win: +\$luckyWinCoins coins'));
    // No black bottom notification patti (Mr. Wrong, 2026-12-16):
    // neither the plain "sent" snackbar nor a win snackbar shows.
    expect(send, isNot(contains('Lucky win! You won \$luckyWinCoins coins')));

    // The win banner helper exists and is wired into both receiver
    // paths (the 3s poll and the LiveKit live event), so every member
    // sees the win when the gift plays.
    expect(room, contains('void _showLuckyWinAnnouncement('));
    expect(room, contains("event['lucky_win_coins']"));
    expect(room, contains('won \$winCoins coins on a Lucky \$giftName'));
    expect(room, contains('_showLuckyWinAnnouncement(\n        event,'));
    expect(room, contains('_showLuckyWinAnnouncement(\n      verifiedEvent,'));
    // Jeevant gate (Mr. Wrong, 2026-12-17/18): win orb 5x se upar;
    // bada top banner sirf 100x ya usse upar, global sabhi rooms me.
    expect(room, contains('final passesBannerGate = multiplier >= 100 && multiplier <= 5000;'));
    expect(room, contains('if (multiplier <= 5) return;'));

    // A Lucky DM gift wins too — the sender sees the win snackbar.
    final dm = File('lib/screens/conversation_screen.dart').readAsStringSync();
    expect(dm, contains("result?['lucky_win_coins']"));
    expect(dm, contains('Lucky win! You won \$dmWinCoins coins'));
  });
}

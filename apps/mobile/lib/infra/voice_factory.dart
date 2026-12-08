import 'livekit_rtc.dart';
import 'realtime.dart';

/// Creates the voice adapter for a room or call. LiveKit is the
/// only voice engine now.
/// [channelType] is one of 'party', 'game' or 'call' — the server
/// mints different token privileges per type.
RtcAdapter createVoiceAdapter({
  required Uri apiBase,
  required String channelType,
  String deviceKey = '',
}) {
  return LiveKitRtcAdapter(
    apiBase: apiBase,
    channelType: channelType,
    deviceKey: deviceKey,
  );
}

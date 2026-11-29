import 'package:flutter_test/flutter_test.dart';
import 'package:driving_buddy/features/voice_buddy/buddy_voice_config.dart';
import 'package:driving_buddy/features/voice_buddy/wake_word_matcher.dart';

void main() {
  group('Jane Low Volume Wake Word Recognition Tests', () {
    const profile = BuddyVoiceProfile.jane;
    const nickname = 'Jane';

    test('Deteksi sapaan Yo Jane', () {
      final res = WakeWordMatcher.match('Yo Jane.', profile: profile, activeNickname: nickname);
      expect(res.kind, WakeMatchKind.wakeOnly);
      expect(res.matchedAlias, contains('jane'));
    });

    test('Deteksi sapaan Jane tunggal', () {
      final res = WakeWordMatcher.match('Jane.', profile: profile, activeNickname: nickname);
      expect(res.kind, WakeMatchKind.wakeOnly);
    });

    test('Deteksi sapaan Halo Jane berulang (Yo Jane, Yo Jane)', () {
      final res = WakeWordMatcher.match('Yo Jane, Yo Jane.', profile: profile, activeNickname: nickname);
      expect(res.kind, WakeMatchKind.wakeOnly);
    });

    test('Deteksi Hei Jane / Hei Jinn dari STT suara kecil', () {
      final res = WakeWordMatcher.match('Hei Jinn.', profile: profile, activeNickname: nickname);
      expect(res.kind, WakeMatchKind.wakeOnly);
    });

    test('Deteksi Jeyn dari STT', () {
      final res = WakeWordMatcher.match('Jane', profile: profile, activeNickname: nickname);
      expect(res.kind, WakeMatchKind.wakeOnly);
    });

    test('Deteksi Eh Jane', () {
      final res = WakeWordMatcher.match('Eh Jane.', profile: profile, activeNickname: nickname);
      expect(res.kind, WakeMatchKind.wakeOnly);
    });

    test('Deteksi Jane disertai perintah (Jane bisa bantu?)', () {
      final res = WakeWordMatcher.match('Jane bisa bantu?', profile: profile, activeNickname: nickname);
      expect(res.kind, WakeMatchKind.commandWithWake);
      expect(res.remainingCommand, contains('bantu'));
    });
  });
}

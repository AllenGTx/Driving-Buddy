import 'package:flutter_test/flutter_test.dart';
import 'package:driving_buddy/features/voice_buddy/wake_word_matcher.dart';
import 'package:driving_buddy/features/voice_buddy/buddy_voice_config.dart';

void main() {
  test('Test STT results from user audio', () {
    final tests = [
      {'text': 'Yo Jane, Yo Jane, Yo Jane.', 'profile': BuddyVoiceProfile.jane, 'nick': 'Jane'},
      {'text': 'Jane, halo, salam.', 'profile': BuddyVoiceProfile.jane, 'nick': 'Jane'},
      {'text': 'Furina Talang, halo Furina, hai Furina.', 'profile': BuddyVoiceProfile.furina, 'nick': 'Furina'},
      {'text': 'Rina, Rina, Rina, Rina.', 'profile': BuddyVoiceProfile.furina, 'nick': 'Rina'},
      {'text': 'Yo Jane.', 'profile': BuddyVoiceProfile.jane, 'nick': 'Jane'},
      {'text': 'John, can you help me?', 'profile': BuddyVoiceProfile.john, 'nick': 'John'},
      {'text': 'Yo John, yo Bro.', 'profile': BuddyVoiceProfile.john, 'nick': 'John'},
      {'text': 'Furina.', 'profile': BuddyVoiceProfile.furina, 'nick': 'Furina'},
      {'text': 'Yo Jane.', 'profile': BuddyVoiceProfile.jane, 'nick': 'Jane'},
      {'text': 'Dean, listen.', 'profile': BuddyVoiceProfile.jane, 'nick': 'Jane'}, // STT misheard Jane as Dean?
      {'text': 'Jane, do you hear me?', 'profile': BuddyVoiceProfile.jane, 'nick': 'Jane'},
      {'text': 'Jade, halo.', 'profile': BuddyVoiceProfile.jane, 'nick': 'Jane'}, // STT misheard Jane as Jade
      {'text': 'Furina.', 'profile': BuddyVoiceProfile.furina, 'nick': 'Furina'},
      {'text': 'Rina, halo.', 'profile': BuddyVoiceProfile.furina, 'nick': 'Rina'},
      {'text': 'Furina, can you listen to me?', 'profile': BuddyVoiceProfile.furina, 'nick': 'Furina'},
      {'text': 'Rina, can you help me?', 'profile': BuddyVoiceProfile.furina, 'nick': 'Rina'},
      {'text': 'Yo Rina, what\'s up?', 'profile': BuddyVoiceProfile.furina, 'nick': 'Rina'},
      {'text': 'Hey Rina, can you hear me?', 'profile': BuddyVoiceProfile.furina, 'nick': 'Rina'},
      {'text': 'J.', 'profile': BuddyVoiceProfile.jane, 'nick': 'Jane'},
    ];

    print('\n=== HASIL DETEKSI WAKE WORD PADA REKAMAN SUARA USER ===');
    for (final t in tests) {
      final text = t['text'] as String;
      final prof = t['profile'] as BuddyVoiceProfile;
      final nick = t['nick'] as String;

      final res = WakeWordMatcher.match(text, profile: prof, activeNickname: nick);
      print('Transkrip STT: "$text" | Target: $nick | Terdeteksi: ${res.kind} (alias: "${res.matchedAlias}", cmd: "${res.remainingCommand}")');
    }
  });
}

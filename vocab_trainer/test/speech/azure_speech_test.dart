// Tests the Azure Speech client against a fake web server, and its helpers.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vocab_trainer/speech/azure_speech.dart';
import 'package:vocab_trainer/support/service_exception.dart';

void main() {
  test('speech locales for deck language codes', () {
    expect(speechLocale('fr-FR'), 'fr-FR');
    expect(speechLocale('fr-ca'), 'fr-CA');
    expect(speechLocale('fr'), 'fr-FR'); // The list's usual region.
    expect(speechLocale('zh-Hant-TW'), 'zh-Hant-TW');
    expect(speechLocale('qaa'), isNull); // Made up.
    expect(speechLocale('gd'), isNull); // No region, not in the list.
  });

  test('picks a voice for the locale, else the language', () {
    const voices = [
      AzureVoice('fr-CA-SylvieNeural', 'fr-CA'),
      AzureVoice('fr-FR-VivienneMultilingualNeural', 'fr-FR'),
      AzureVoice('fr-FR-DeniseNeural', 'fr-FR'),
      AzureVoice('en-GB-SoniaNeural', 'en-GB'),
    ];
    expect(
      AzureSpeech.pickVoice(voices, 'fr-FR')?.shortName,
      'fr-FR-DeniseNeural',
    ); // Not the multilingual one.
    expect(
      AzureSpeech.pickVoice(voices, 'fr-CA')?.shortName,
      'fr-CA-SylvieNeural',
    );
    expect(
      AzureSpeech.pickVoice(voices, 'fr-BE')?.shortName,
      'fr-FR-DeniseNeural',
    ); // Same language, other region.
    expect(AzureSpeech.pickVoice(voices, 'de-DE'), isNull);
    expect(AzureSpeech.pickVoice(voices, 'qaa'), isNull);
  });

  test('text-to-speech request, escaping, and waiting when told to', () async {
    final requests = <http.Request>[];
    final waits = <Duration>[];
    var calls = 0;
    final azure = AzureSpeech(
      key: 'k',
      region: 'uksouth',
      wait: (d) async => waits.add(d),
      client: MockClient((r) async {
        requests.add(r);
        calls++;
        // "Too many requests" twice, then the audio.
        if (calls <= 2) {
          return http.Response('', 429, headers: {'retry-after': '7'});
        }
        return http.Response.bytes([1, 2, 3], 200);
      }),
    );

    final audio = await azure.speak(
      'Tom & Jerry <3',
      const AzureVoice('en-GB-SoniaNeural', 'en-GB'),
    );

    expect(audio, [1, 2, 3]);
    expect(waits, [const Duration(seconds: 7), const Duration(seconds: 7)]);
    final request = requests.last;
    expect(
      request.url.toString(),
      'https://uksouth.tts.speech.microsoft.com/cognitiveservices/v1',
    );
    expect(request.headers['Ocp-Apim-Subscription-Key'], 'k');
    expect(request.body, contains('<voice name="en-GB-SoniaNeural">'));
    expect(request.body, contains('Tom &amp; Jerry &lt;3'));
  });

  test('pronunciation request and scores', () async {
    late http.Request request;
    final azure = AzureSpeech(
      key: 'k',
      region: 'uksouth',
      client: MockClient((r) async {
        request = r;
        return http.Response(
          jsonEncode({
            'RecognitionStatus': 'Success',
            'NBest': [
              {
                'Display': 'La cuisine.',
                'AccuracyScore': 90,
                'PronScore': 86.5,
              },
            ],
          }),
          200,
        );
      }),
    );

    final score = await azure.assess(
      wav: Uint8List.fromList([0, 1]),
      text: 'la cuisine',
      locale: 'fr-FR',
    );

    expect(score, 86.5);
    expect(request.url.host, 'uksouth.stt.speech.microsoft.com');
    expect(request.url.queryParameters['language'], 'fr-FR');
    final settings =
        jsonDecode(
              utf8.decode(
                base64.decode(request.headers['Pronunciation-Assessment']!),
              ),
            )
            as Map;
    expect(settings['ReferenceText'], 'la cuisine');
    expect(settings['EnableMiscue'], isTrue);
  });

  test('reading assessment replies', () {
    expect(
      AzureSpeech.scoreFrom({
        'RecognitionStatus': 'Success',
        'NBest': [
          {
            'PronunciationAssessment': {'PronScore': 71.0},
          },
        ],
      }),
      71.0,
    ); // The nested layout.
    expect(AzureSpeech.scoreFrom({'RecognitionStatus': 'NoMatch'}), 0);
    expect(
      AzureSpeech.scoreFrom({'RecognitionStatus': 'InitialSilenceTimeout'}),
      isNull,
    );
    expect(
      () => AzureSpeech.scoreFrom({'RecognitionStatus': 'Error'}),
      throwsA(isA<ServiceException>()),
    );
  });

  test('a wrong key becomes a message for the user', () async {
    final azure = AzureSpeech(
      key: 'bad',
      region: 'uksouth',
      client: MockClient((_) async => http.Response('', 401)),
    );
    expect(
      azure.voices(),
      throwsA(
        isA<ServiceException>().having(
          (e) => e.message,
          'message',
          contains('didn\'t accept the key'),
        ),
      ),
    );
  });
}

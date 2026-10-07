// Azure AI Speech, over its REST API (plain web requests, no SDK): the list
// of voices and text-to-speech, which both apps use to read cards aloud, and
// pronunciation assessment, which only the AI app's grader uses. Tested with
// a fake web client in test/speech/azure_speech_test.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../data/languages.dart';
import '../support/service_exception.dart';

/// One of Azure's voices, e.g. `fr-FR-DeniseNeural` for `fr-FR`.
class AzureVoice {
  const AzureVoice(this.shortName, this.locale);

  final String shortName;
  final String locale;
}

/// The locale speech services need (e.g. `fr-FR`) for a deck's language
/// code: the code itself if it names a region, otherwise the region the
/// language list uses (`fr` → `fr-FR`). Null for a made-up code, or a code
/// with no region that isn't in the list: no speech service would know it.
String? speechLocale(String code) {
  if (isMadeUpCode(code)) return null;
  final parts = code.split('-');
  if (parts.length == 2) {
    return '${parts[0].toLowerCase()}-${parts[1].toUpperCase()}';
  }
  if (parts.length > 2) return code; // e.g. zh-Hant-TW: leave it alone.
  final base = baseLanguage(code);
  return commonLanguages.where((o) => o.base == base).firstOrNull?.code;
}

class AzureSpeech {
  AzureSpeech({
    required this.key,
    required this.region,
    http.Client? client,
    Future<void> Function(Duration)? wait,
  }) : _client = client ?? http.Client(),
       _wait = wait ?? Future<void>.delayed;

  final String key;
  final String region;
  final http.Client _client;

  /// Pauses before a retry. Tests pass one that doesn't really wait.
  final Future<void> Function(Duration) _wait;

  List<AzureVoice>? _voices;

  Map<String, String> get _keyHeader => {'Ocp-Apim-Subscription-Key': key};

  /// Every voice Azure offers in this region (fetched once, then kept).
  Future<List<AzureVoice>> voices() async {
    final cached = _voices;
    if (cached != null) return cached;
    final response = await _send(
      'get the list of voices',
      () => _client.get(
        Uri.parse(
          'https://$region.tts.speech.microsoft.com/cognitiveservices'
          '/voices/list',
        ),
        headers: _keyHeader,
      ),
    );
    final list = jsonDecode(utf8.decode(response.bodyBytes)) as List;
    return _voices = [
      for (final voice in list.cast<Map>())
        AzureVoice('${voice['ShortName']}', '${voice['Locale']}'),
    ];
  }

  /// A voice for a deck's language code: one for exactly that locale if
  /// there is one, else for the language list's usual region (fr-BE has
  /// none, so fr-FR), else for any region of the language. Prefers ordinary
  /// voices over "multilingual" ones. Null if Azure has none.
  static AzureVoice? pickVoice(List<AzureVoice> voices, String code) {
    final locale = speechLocale(code);
    if (locale == null) return null;
    final base = baseLanguage(locale);
    final usual = speechLocale(base);
    List<AzureVoice> inLocale(String? l) => [
      for (final v in voices)
        if (v.locale.toLowerCase() == l?.toLowerCase()) v,
    ];
    for (final pool in [
      inLocale(locale),
      inLocale(usual),
      [
        for (final v in voices)
          if (baseLanguage(v.locale) == base) v,
      ],
    ]) {
      if (pool.isEmpty) continue;
      return pool
              .where((v) => !v.shortName.contains('Multilingual'))
              .firstOrNull ??
          pool.first;
    }
    return null;
  }

  /// Text-to-speech: [text] read by [voice], as MP3 bytes. On the free tier
  /// Azure allows about 20 clips a minute and says "too many requests"
  /// beyond that, so this waits and tries again.
  Future<Uint8List> speak(String text, AzureVoice voice) async {
    final ssml =
        '<speak version="1.0" '
        'xmlns="http://www.w3.org/2001/10/synthesis" '
        'xml:lang="${voice.locale}"><voice name="${voice.shortName}">'
        '${escapeXml(text)}</voice></speak>';
    final response = await _send(
      'make the audio',
      () => _client.post(
        Uri.parse(
          'https://$region.tts.speech.microsoft.com/cognitiveservices/v1',
        ),
        headers: {
          ..._keyHeader,
          'Content-Type': 'application/ssml+xml',
          'X-Microsoft-OutputFormat': 'audio-24khz-48kbitrate-mono-mp3',
          'User-Agent': 'vocab_trainer',
        },
        body: utf8.encode(ssml),
      ),
      retries: 12,
    );
    return response.bodyBytes;
  }

  /// Pronunciation assessment: how well [wav] (16 kHz, 16-bit mono) says
  /// [text] in [locale], from 0 to 100. Null if Azure heard no speech in it.
  /// Something said that doesn't match at all scores 0.
  Future<double?> assess({
    required Uint8List wav,
    required String text,
    required String locale,
  }) async {
    // The settings travel as base64-encoded JSON in a header.
    final settings = base64.encode(
      utf8.encode(
        jsonEncode({
          'ReferenceText': text,
          'GradingSystem': 'HundredMark',
          'Granularity': 'Word',
          'Dimension': 'Comprehensive',
          // Compares the words said with the expected ones, so a different word
          // scores badly rather than being judged on its own sounds.
          'EnableMiscue': true,
        }),
      ),
    );
    final response = await _send(
      'check your pronunciation',
      () => _client.post(
        Uri.https(
          '$region.stt.speech.microsoft.com',
          '/speech/recognition/conversation/cognitiveservices/v1',
          {'language': locale, 'format': 'detailed'},
        ),
        headers: {
          ..._keyHeader,
          'Content-Type': 'audio/wav; codecs=audio/pcm; samplerate=16000',
          'Accept': 'application/json',
          'Pronunciation-Assessment': settings,
        },
        body: wav,
      ),
    );
    return scoreFrom(jsonDecode(utf8.decode(response.bodyBytes)) as Map);
  }

  /// The score in an assessment reply. Public for the tests.
  static double? scoreFrom(Map json) {
    switch (json['RecognitionStatus']) {
      case 'Success':
        final best = (json['NBest'] as List?)?.firstOrNull as Map?;
        // The scores sit in the best result, or (in some versions of the
        // API) in a PronunciationAssessment block inside it.
        final scores = (best?['PronunciationAssessment'] as Map?) ?? best;
        final score = scores?['PronScore'] ?? scores?['AccuracyScore'];
        if (score is num) return score.toDouble();
        throw ServiceException('Azure didn\'t send a score.');
      case 'NoMatch':
        return 0; // Speech, but nothing like the answer.
      case 'InitialSilenceTimeout' || 'BabbleTimeout':
        return null; // No speech found.
      case final status:
        throw ServiceException('Azure couldn\'t check it ($status).');
    }
  }

  /// Sends a request, turning failures into [ServiceException]s that say what
  /// went wrong. Retries "too many requests" up to [retries] times.
  Future<http.Response> _send(
    String doing,
    Future<http.Response> Function() request, {
    int retries = 0,
  }) async {
    for (var attempt = 0; ; attempt++) {
      final http.Response response;
      try {
        response = await request().timeout(const Duration(seconds: 30));
      } on TimeoutException {
        throw ServiceException('Azure took too long to $doing.');
      } on Exception catch (e) {
        throw ServiceException(
          'Couldn\'t reach Azure to $doing. Check the phone is online. ($e)',
        );
      }
      if (response.statusCode == 200) return response;
      if (response.statusCode == 429 && attempt < retries) {
        final seconds = int.tryParse(response.headers['retry-after'] ?? '');
        await _wait(Duration(seconds: seconds ?? 5));
        continue;
      }
      throw ServiceException(switch (response.statusCode) {
        401 || 403 =>
          'Azure didn\'t accept the key or region. Check '
              'AZURE_SPEECH_KEY and AZURE_SPEECH_REGION in ai_keys.json.',
        429 =>
          'Azure is getting too many requests (the free tier allows '
              'about 20 a minute). Try again in a minute.',
        400 => 'Azure couldn\'t $doing: it may not support this language.',
        final code => 'Azure couldn\'t $doing (error $code).',
      });
    }
  }
}

/// [text] made safe to put inside XML (the text-to-speech request).
String escapeXml(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

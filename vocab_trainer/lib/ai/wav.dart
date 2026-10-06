// Wraps raw microphone sound in a WAV file's header, the format Azure's
// pronunciation assessment takes.

import 'dart:typed_data';

/// A WAV file holding [pcm]: 16-bit little-endian samples, mono.
Uint8List wavFromPcm16(Uint8List pcm, {int sampleRate = 16000}) {
  const channels = 1;
  const bytesPerSample = 2;
  // The 44-byte header, field by field (like Python's struct.pack).
  final header = ByteData(44);
  void text(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      header.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  header.setUint32(4, 36 + pcm.length, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  header.setUint32(16, 16, Endian.little); // Size of this section.
  header.setUint16(20, 1, Endian.little); // 1 = plain PCM.
  header.setUint16(22, channels, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(
    28,
    sampleRate * channels * bytesPerSample,
    Endian.little,
  ); // Per second.
  header.setUint16(32, channels * bytesPerSample, Endian.little);
  header.setUint16(34, 16, Endian.little); // Bits per sample.
  text(36, 'data');
  header.setUint32(40, pcm.length, Endian.little);
  return (BytesBuilder(copy: false)
        ..add(header.buffer.asUint8List())
        ..add(pcm))
      .takeBytes();
}

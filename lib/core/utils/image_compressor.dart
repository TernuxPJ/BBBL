import 'dart:convert';
import 'dart:typed_data';
import 'package:image/image.dart' as img;

/// Pure-Dart image compression and base64 data-URI utilities for photos & avatars.
class ImageCompressor {
  ImageCompressor._();

  /// Compresses a chat photo to max 1080px on the longest edge as JPEG (quality 78)
  /// and returns a `data:image/jpeg;base64,...` string ready for WebSocket transport.
  static String? compressChatPhoto(Uint8List rawBytes) {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) return null;

    img.Image resized = decoded;
    const maxEdge = 1080;
    if (decoded.width > maxEdge || decoded.height > maxEdge) {
      resized = decoded.width >= decoded.height
          ? img.copyResize(decoded, width: maxEdge, interpolation: img.Interpolation.linear)
          : img.copyResize(decoded, height: maxEdge, interpolation: img.Interpolation.linear);
    }

    var quality = 78;
    var jpg = img.encodeJpg(resized, quality: quality);
    while (jpg.length > 350 * 1024 && quality > 42) {
      quality -= 10;
      jpg = img.encodeJpg(resized, quality: quality);
    }
    return 'data:image/jpeg;base64,${base64Encode(jpg)}';
  }

  /// Center-crops and compresses a profile avatar to 192x192 JPEG (~12-25 KB).
  static String? compressAvatar(Uint8List rawBytes) {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) return null;

    final square = img.copyResizeCropSquare(
      decoded,
      size: 192,
      interpolation: img.Interpolation.linear,
    );
    final jpg = img.encodeJpg(square, quality: 82);
    return 'data:image/jpeg;base64,${base64Encode(jpg)}';
  }

  static final Map<String, Uint8List> _decodeCache = <String, Uint8List>{};
  static const int _maxCacheEntries = 64;

  /// Decodes a `data:image/...;base64,...` URI or raw base64 string into bytes
  /// with an in-memory LRU cache to prevent image flicker & scroll jumps on rebuild.
  static Uint8List? decodeDataUri(String? dataUri) {
    if (dataUri == null || dataUri.trim().isEmpty) return null;
    final trimmed = dataUri.trim();
    final cached = _decodeCache[trimmed];
    if (cached != null) return cached;
    try {
      final commaIndex = trimmed.indexOf(',');
      final payload = commaIndex >= 0 ? trimmed.substring(commaIndex + 1) : trimmed;
      final bytes = base64Decode(payload);
      if (_decodeCache.length >= _maxCacheEntries) {
        _decodeCache.remove(_decodeCache.keys.first);
      }
      _decodeCache[trimmed] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }
}

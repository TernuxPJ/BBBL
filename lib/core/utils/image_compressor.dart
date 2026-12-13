import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Top-level isolate worker for compressing a chat photo off the UI thread.
Uint8List? _compressChatPhotoBytesIsolate(Uint8List rawBytes) {
  try {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) return null;

    img.Image resized = decoded;
    const maxEdge = 1280;
    if (decoded.width > maxEdge || decoded.height > maxEdge) {
      resized = decoded.width >= decoded.height
          ? img.copyResize(
              decoded,
              width: maxEdge,
              interpolation: img.Interpolation.linear,
            )
          : img.copyResize(
              decoded,
              height: maxEdge,
              interpolation: img.Interpolation.linear,
            );
    }

    var quality = 80;
    var jpg = img.encodeJpg(resized, quality: quality);
    while (jpg.length > 420 * 1024 && quality > 46) {
      quality -= 8;
      jpg = img.encodeJpg(resized, quality: quality);
    }
    return Uint8List.fromList(jpg);
  } catch (_) {
    return null;
  }
}

/// Top-level isolate worker for center-cropping and compressing an avatar.
String? _compressAvatarIsolate(Uint8List rawBytes) {
  try {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) return null;

    final square = img.copyResizeCropSquare(
      decoded,
      size: 192,
      interpolation: img.Interpolation.linear,
    );
    final jpg = img.encodeJpg(square, quality: 82);
    return 'data:image/jpeg;base64,${base64Encode(jpg)}';
  } catch (_) {
    return null;
  }
}

/// Pure-Dart image compression and base64 data-URI utilities for photos & avatars.
class ImageCompressor {
  ImageCompressor._();

  /// Compresses a chat photo off the UI thread and returns JPEG bytes.
  static Future<Uint8List?> compressChatPhotoBytesAsync(Uint8List rawBytes) {
    return compute(_compressChatPhotoBytesIsolate, rawBytes);
  }

  /// Compresses a chat photo off the UI thread and returns a `data:image/jpeg;base64,...` URI.
  static Future<String?> compressChatPhotoAsync(Uint8List rawBytes) async {
    final jpg = await compute(_compressChatPhotoBytesIsolate, rawBytes);
    if (jpg == null || jpg.isEmpty) return null;
    return 'data:image/jpeg;base64,${base64Encode(jpg)}';
  }

  /// Synchronous fallback for small/inline callers.
  static String? compressChatPhoto(Uint8List rawBytes) {
    final jpg = _compressChatPhotoBytesIsolate(rawBytes);
    if (jpg == null || jpg.isEmpty) return null;
    return 'data:image/jpeg;base64,${base64Encode(jpg)}';
  }

  /// Center-crops and compresses a profile avatar to 192x192 JPEG (~12-25 KB) off the UI thread.
  static Future<String?> compressAvatarAsync(Uint8List rawBytes) {
    return compute(_compressAvatarIsolate, rawBytes);
  }

  /// Synchronous avatar compression fallback.
  static String? compressAvatar(Uint8List rawBytes) {
    return _compressAvatarIsolate(rawBytes);
  }

  // Compact LRU cache keyed by lightweight fingerprint instead of storing full 500KB strings as keys.
  static final Map<String, Uint8List> _decodeCache = <String, Uint8List>{};
  static const int _maxCacheEntries = 72;

  static String _cacheKey(String data) {
    final len = data.length;
    if (len <= 96) return data;
    final head = data.substring(0, 48);
    final tail = data.substring(len - 48);
    final midIdx = len ~/ 2;
    final mid = data.substring(midIdx - 16, midIdx + 16);
    return '$len|$head|$mid|$tail';
  }

  /// Decodes a `data:image/...;base64,...` URI or raw base64 string into bytes
  /// with a true LRU cache to prevent image flicker & scroll jumps on rebuild.
  static Uint8List? decodeDataUri(String? dataUri) {
    if (dataUri == null || dataUri.trim().isEmpty) return null;
    final trimmed = dataUri.trim();
    final key = _cacheKey(trimmed);
    final cached = _decodeCache.remove(key);
    if (cached != null) {
      // Touch entry (move to MRU position)
      _decodeCache[key] = cached;
      return cached;
    }
    try {
      final commaIndex = trimmed.indexOf(',');
      final payload =
          commaIndex >= 0 ? trimmed.substring(commaIndex + 1) : trimmed;
      final bytes = base64Decode(payload);
      if (_decodeCache.length >= _maxCacheEntries) {
        _decodeCache.remove(_decodeCache.keys.first);
      }
      _decodeCache[key] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static void clearCache() {
    _decodeCache.clear();
  }
}

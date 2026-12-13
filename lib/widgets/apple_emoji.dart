import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/theme/bbbl_theme.dart';

/// Fast O(1) registry of locally bundled Apple emoji PNGs (`assets/emojis/apple/*.png`).
class AppleEmojiRegistry {
  AppleEmojiRegistry._();

  static const String _prefix = 'assets/emojis/apple/';
  static const String _emojiFontAsset = 'assets/fonts/AppleColorEmoji.ttf';
  static final Set<String> _available = <String>{};
  static bool _initialized = false;
  static bool _emojiFontLoaded = false;

  static bool get hasBundledAssets => _available.isNotEmpty;

  /// Dynamically registers bundled AppleColorEmoji.ttf (when fetched during CI)
  /// so EditableText / TextField has Apple emoji fallback when PNGs are absent.
  static Future<void> loadEmojiFont() async {
    if (_emojiFontLoaded) return;
    _emojiFontLoaded = true;
    try {
      final data = await rootBundle.load(_emojiFontAsset);
      final loader = FontLoader(BbblTheme.fontEmoji);
      loader.addFont(Future<ByteData>.value(data));
      await loader.load();
    } catch (_) {
      // Optional asset in local dev builds; PNG overlay + system fallback remain active.
    }
  }

  /// Loads all bundled Apple emoji asset paths from Flutter's AssetManifest once at startup.
  static Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      for (final key in manifest.listAssets()) {
        if (key.startsWith(_prefix) && key.endsWith('.png')) {
          _available.add(key);
        }
      }
    } catch (_) {
      // Graceful fallback to native font glyphs if manifest cannot be read.
    }
  }

  /// Returns true if [text] consists exclusively of 1..3 emojis (plus optional spaces).
  static bool isEmojiOnly(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    var emojiCount = 0;
    for (final cluster in trimmed.characters) {
      if (cluster.trim().isEmpty) continue;
      if (resolveAsset(cluster) == null) return false;
      emojiCount++;
      if (emojiCount > 3) return false;
    }
    return emojiCount >= 1;
  }

  /// Resolves a Unicode emoji grapheme cluster to its bundled Apple PNG asset path, or null.
  static String? resolveAsset(String cluster) {
    if (_available.isEmpty || cluster.isEmpty) return null;

    // Fast path: skip pure ASCII / standard Latin / Persian characters.
    final first = cluster.runes.first;
    if (first < 0x2000 &&
        first != 0x00A9 &&
        first != 0x00AE &&
        !(first >= 0x0030 && first <= 0x0039) &&
        first != 0x0023 &&
        first != 0x002A) {
      return null;
    }

    final exactHex = cluster.runes
        .map((r) => r.toRadixString(16).toLowerCase())
        .join('-');
    final exactPath = '$_prefix$exactHex.png';
    if (_available.contains(exactPath)) return exactPath;

    // Many single-codepoint emojis in emoji-datasource-apple omit fe0f.
    final noFe0fHex = cluster.runes
        .where((r) => r != 0xFE0F)
        .map((r) => r.toRadixString(16).toLowerCase())
        .join('-');
    if (noFe0fHex.isNotEmpty && noFe0fHex != exactHex) {
      final noFe0fPath = '$_prefix$noFe0fHex.png';
      if (_available.contains(noFe0fPath)) return noFe0fPath;
    }

    // Some keycap/heart symbols include fe0f in filename when input omitted it.
    if (!exactHex.contains('fe0f')) {
      final withFe0fPath = '$_prefix$exactHex-fe0f.png';
      if (_available.contains(withFe0fPath)) return withFe0fPath;
    }

    return null;
  }
}

/// TextEditingController that makes bundled Apple-emoji clusters transparent inside
/// EditableText while keeping 100% native UTF-16 cursor, selection, IME, and RTL behavior.
/// Pair with [AppleEmojiComposerOverlay] to paint the crisp Apple Emoji PNGs on top.
class AppleEmojiTextEditingController extends TextEditingController {
  AppleEmojiTextEditingController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final baseStyle = style ?? const TextStyle();
    if (!AppleEmojiRegistry.hasBundledAssets || text.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }

    final spans = <InlineSpan>[];
    final buf = StringBuffer();
    var hasAnyEmoji = false;

    for (final cluster in text.characters) {
      final asset = AppleEmojiRegistry.resolveAsset(cluster);
      if (asset != null) {
        hasAnyEmoji = true;
        if (buf.isNotEmpty) {
          spans.add(TextSpan(text: buf.toString(), style: baseStyle));
          buf.clear();
        }
        spans.add(
          TextSpan(
            text: cluster,
            style: baseStyle.copyWith(color: Colors.transparent),
          ),
        );
      } else {
        buf.write(cluster);
      }
    }

    if (!hasAnyEmoji) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }

    if (buf.isNotEmpty) {
      spans.add(TextSpan(text: buf.toString(), style: baseStyle));
    }

    return TextSpan(style: baseStyle, children: spans);
  }
}

/// Paints crisp bundled Apple Emoji PNGs directly over transparent emoji glyphs
/// inside a [TextField] controlled by [AppleEmojiTextEditingController].
class AppleEmojiComposerOverlay extends StatelessWidget {
  const AppleEmojiComposerOverlay({
    super.key,
    required this.controller,
    required this.scrollController,
    required this.style,
    required this.textDirection,
    required this.contentPadding,
    required this.child,
  });

  final TextEditingController controller;
  final ScrollController scrollController;
  final TextStyle style;
  final TextDirection textDirection;
  final EdgeInsets contentPadding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        if (AppleEmojiRegistry.hasBundledAssets)
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRect(
                child: AnimatedBuilder(
                  animation: Listenable.merge([controller, scrollController]),
                  builder: (context, _) {
                    final text = controller.text;
                    if (text.isEmpty) return const SizedBox.shrink();

                    // Collect UTF-16 ranges of clusters with bundled Apple PNGs
                    final matches = <({int start, int end, String asset})>[];
                    var offset = 0;
                    for (final cluster in text.characters) {
                      final len = cluster.length;
                      final asset = AppleEmojiRegistry.resolveAsset(cluster);
                      if (asset != null) {
                        matches.add((start: offset, end: offset + len, asset: asset));
                      }
                      offset += len;
                    }
                    if (matches.isEmpty) return const SizedBox.shrink();

                    final scrollOffset = scrollController.hasClients
                        ? scrollController.offset
                        : 0.0;
                    final textScaler = MediaQuery.textScalerOf(context);

                    return LayoutBuilder(
                      builder: (context, constraints) {
                        final maxTextWidth = math.max(
                          1.0,
                          constraints.maxWidth - contentPadding.horizontal,
                        );
                        final resolvedStyle =
                            DefaultTextStyle.of(context).style.merge(style);
                        final painter = TextPainter(
                          text: TextSpan(text: text, style: resolvedStyle),
                          textDirection: textDirection,
                          textScaler: textScaler,
                        )..layout(minWidth: maxTextWidth, maxWidth: maxTextWidth);

                        final positioned = <Widget>[];
                        final baseEmojiSize = (style.fontSize ?? 13.5) * 1.24;

                        for (final m in matches) {
                          final boxes = painter.getBoxesForSelection(
                            TextSelection(baseOffset: m.start, extentOffset: m.end),
                          );
                          if (boxes.isEmpty) continue;
                          final box = boxes.first;
                          final boxW = (box.right - box.left).abs();
                          final boxH = (box.bottom - box.top).abs();
                          final drawSize = math.max(
                            baseEmojiSize,
                            math.min(boxW, boxH) * 0.96,
                          );
                          final caretPos = TextPosition(offset: m.start);
                          final caretOffset =
                              painter.getOffsetForCaret(caretPos, Rect.zero);
                          final caretHeight =
                              painter.getFullHeightForCaret(caretPos, Rect.zero) ??
                                  boxH;
                          final left = contentPadding.left +
                              box.left +
                              (boxW - drawSize) / 2.0;
                          final top = contentPadding.top +
                              caretOffset.dy +
                              (caretHeight - drawSize) / 2.0 -
                              scrollOffset;

                          positioned.add(
                            Positioned(
                              left: left,
                              top: top,
                              width: drawSize,
                              height: drawSize,
                              child: Image.asset(
                                m.asset,
                                width: drawSize,
                                height: drawSize,
                                cacheWidth: (drawSize * 2).round(),
                                cacheHeight: (drawSize * 2).round(),
                                fit: BoxFit.contain,
                                filterQuality: FilterQuality.low,
                                gaplessPlayback: true,
                              ),
                            ),
                          );
                        }
                        painter.dispose();

                        return Stack(
                          clipBehavior: Clip.none,
                          children: positioned,
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Renders a single Apple emoji PNG (with crisp text fallback if asset is absent).
class AppleEmoji extends StatelessWidget {
  const AppleEmoji(
    this.emoji, {
    super.key,
    this.size = 20,
  });

  final String emoji;
  final double size;

  @override
  Widget build(BuildContext context) {
    final asset = AppleEmojiRegistry.resolveAsset(emoji);
    if (asset != null) {
      return Image.asset(
        asset,
        width: size,
        height: size,
        cacheWidth: (size * 2).round(),
        cacheHeight: (size * 2).round(),
        fit: BoxFit.contain,
        filterQuality: FilterQuality.low,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => Text(
          emoji,
          style: TextStyle(
            fontFamily: BbblTheme.fontEmoji,
            fontFamilyFallback: BbblTheme.fontFallback,
            fontSize: size * 0.85,
            height: 1.0,
          ),
        ),
      );
    }
    return Text(
      emoji,
      style: TextStyle(
        fontFamily: BbblTheme.fontEmoji,
        fontFamilyFallback: BbblTheme.fontFallback,
        fontSize: size * 0.85,
        height: 1.0,
      ),
    );
  }
}

/// Renders bilingual text with every Unicode emoji seamlessly replaced by its bundled Apple PNG.
class AppleEmojiText extends StatelessWidget {
  const AppleEmojiText(
    this.text, {
    super.key,
    required this.style,
    this.textDirection,
    this.maxLines,
    this.overflow,
    this.allowJumbo = false,
  });

  final String text;
  final TextStyle style;
  final TextDirection? textDirection;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool allowJumbo;

  @override
  Widget build(BuildContext context) {
    final isJumbo = allowJumbo && AppleEmojiRegistry.isEmojiOnly(text);
    final emojiSize = isJumbo ? 28.0 : (style.fontSize ?? 13.5) * 1.24;
    final spans = <InlineSpan>[];
    final buf = StringBuffer();
    var hasAppleEmoji = false;

    for (final cluster in text.characters) {
      final asset = AppleEmojiRegistry.resolveAsset(cluster);
      if (asset != null) {
        hasAppleEmoji = true;
        if (buf.isNotEmpty) {
          spans.add(TextSpan(text: buf.toString()));
          buf.clear();
        }
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: isJumbo ? 2.5 : 1),
              child: Image.asset(
                asset,
                width: emojiSize,
                height: emojiSize,
                cacheWidth: (emojiSize * 2).round(),
                cacheHeight: (emojiSize * 2).round(),
                fit: BoxFit.contain,
                filterQuality: FilterQuality.low,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => Text(
                  cluster,
                  style: style.copyWith(fontSize: emojiSize * 0.85),
                ),
              ),
            ),
          ),
        );
      } else {
        buf.write(cluster);
      }
    }

    if (!hasAppleEmoji) {
      return Text(
        text,
        style: style,
        textDirection: textDirection,
        maxLines: maxLines,
        overflow: overflow,
      );
    }

    if (buf.isNotEmpty) {
      spans.add(TextSpan(text: buf.toString()));
    }

    return Text.rich(
      TextSpan(style: style, children: spans),
      textDirection: textDirection,
      maxLines: maxLines,
      overflow: overflow ?? TextOverflow.clip,
    );
  }
}

/// Monochrome Black & White Apple Emoji Picker for chat composer and message reactions.
Future<void> showAppleEmojiPicker(
  BuildContext context, {
  required ValueChanged<String> onSelected,
  String title = 'Apple Emojis',
}) {
  return showBbblAnimatedDialog<void>(
    context: context,
    barrierLabel: title,
    builder: (ctx) => _AppleEmojiPickerDialog(
      title: title,
      onSelected: (emoji) {
        Navigator.of(ctx).pop();
        onSelected(emoji);
      },
    ),
  );
}

class _AppleEmojiPickerDialog extends StatefulWidget {
  const _AppleEmojiPickerDialog({
    required this.title,
    required this.onSelected,
  });

  final String title;
  final ValueChanged<String> onSelected;

  @override
  State<_AppleEmojiPickerDialog> createState() => _AppleEmojiPickerDialogState();
}

class _AppleEmojiPickerDialogState extends State<_AppleEmojiPickerDialog> {
  int _tab = 0;

  static const List<({String label, String icon, List<String> emojis})> _categories = [
    (
      label: 'Smileys',
      icon: '😀',
      emojis: [
        '😀', '😃', '😄', '😁', '😆', '😅', '🤣', '😂',
        '🙂', '😉', '😊', '😇', '🥰', '😍', '🤩', '😘',
        '😋', '😛', '😜', '🤪', '😝', '🤑', '🤗', '🤭',
        '🤫', '🤔', '🫡', '🤐', '🤨', '😐', '😑', '😶',
        '😏', '😒', '🙄', '😬', '😮‍💨', '😌', '😔', '😪',
        '😴', '😷', '🤒', '🥵', '🥶', '🥴', '😵', '🤯',
        '🤠', '🥳', '🥸', '😎', '🤓', '🧐', '😕', '😟',
        '😮', '😯', '😲', '😳', '🥺', '🥹', '😢', '😭',
        '😱', '😖', '😞', '😓', '😤', '😡', '🤬', '💀',
      ],
    ),
    (
      label: 'Gestures',
      icon: '👍',
      emojis: [
        '👍', '👎', '👌', '🤌', '🤏', '✌️', '🤞', '🫰',
        '🤟', '🤘', '🤙', '👈', '👉', '👆', '👇', '☝️',
        '👋', '🤚', '🖐️', '✋', '🖖', '👏', '🙌', '🫶',
        '👐', '🤲', '🤝', '🙏', '✍️', '💪', '👀', '🧠',
      ],
    ),
    (
      label: 'Hearts',
      icon: '❤️',
      emojis: [
        '❤️', '🧡', '💛', '💚', '💙', '💜', '🖤', '🤍',
        '🤎', '💔', '❤️‍🔥', '❤️‍🩹', '💕', '💞', '💓', '💗',
        '💖', '💘', '💝', '💟', '💋', '💌', '🌹', '🥀',
      ],
    ),
    (
      label: 'Reactions',
      icon: '🔥',
      emojis: [
        '🔥', '✨', '⭐', '🌟', '💫', '⚡', '💥', '💯',
        '🎉', '🎊', '🎈', '🏆', '🥇', '🎯', '🚀', '💎',
        '👑', '🎵', '🎶', '🔔', '✅', '❌', '❓', '❗',
      ],
    ),
    (
      label: 'Gaming',
      icon: '🎮',
      emojis: [
        '🎮', '🕹️', '🎧', '💻', '🖥️', '⌨️', '🖱️', '📱',
        '⚔️', '🛡️', '🏹', '💣', '🧨', '🎲', '♟️', '🧩',
        '☕', '🍕', '🍔', '🍟', '🍿', '🍩', '🥤', '🌙',
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final current = _categories[_tab];
    return Dialog(
      backgroundColor: BbblColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BbblColors.border),
      ),
      child: SizedBox(
        width: 396,
        height: 410,
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 10),
              child: Row(
                children: [
                  Text(
                    widget.title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: BbblColors.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 17),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: BbblColors.border),
            // Category Tabs
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  for (var i = 0; i < _categories.length; i++)
                    Expanded(
                      child: InkWell(
                        onTap: () => setState(() => _tab = i),
                        borderRadius: BorderRadius.circular(8),
                        splashFactory: NoSplash.splashFactory,
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          decoration: BoxDecoration(
                            color: _tab == i ? BbblColors.surfaceHover : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: _tab == i ? BbblColors.border : Colors.transparent,
                            ),
                          ),
                          child: Center(
                            child: AppleEmoji(_categories[i].icon, size: 20),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1, color: BbblColors.borderSubtle),
            // Grid
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.all(12),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 8,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                ),
                itemCount: current.emojis.length,
                itemBuilder: (ctx, idx) {
                  final emoji = current.emojis[idx];
                  return InkWell(
                    onTap: () => widget.onSelected(emoji),
                    borderRadius: BorderRadius.circular(8),
                    splashFactory: NoSplash.splashFactory,
                    hoverColor: BbblColors.surfaceHover,
                    child: Center(
                      child: AppleEmoji(emoji, size: 26),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

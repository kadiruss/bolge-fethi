import 'package:material_ui/material_ui.dart';

/// Oyuncu fotoğrafı. http(s) ve `data:image/...;base64,` adreslerini destekler;
/// fotoğraf yoksa (veya yüklenemezse) renkli daire üstünde baş harf gösterir.
class PlayerAvatar extends StatelessWidget {
  const PlayerAvatar(
    this.url, {
    super.key,
    this.fallbackColor,
    this.name,
    this.radius = 20,
  });

  final String? url;
  final Color? fallbackColor;
  final String? name;
  final double radius;

  static final _memoryCache = <String, MemoryImage>{};

  /// [url] için ImageProvider (desteklenmiyorsa null).
  static ImageProvider? imageFor(String? url) {
    if (url == null || url.isEmpty) return null;
    if (url.startsWith('data:image/')) {
      final cached = _memoryCache.remove(url);
      if (cached != null) {
        _memoryCache[url] = cached;
        return cached;
      }
      try {
        final bytes = UriData.parse(url).contentAsBytes();
        final img = MemoryImage(bytes);
        _memoryCache[url] = img;
        if (_memoryCache.length > 40) {
          _memoryCache.remove(_memoryCache.keys.first);
        }
        return img;
      } catch (_) {
        return null;
      }
    }
    if (url.startsWith('http://') || url.startsWith('https://')) {
      return NetworkImage(url);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = fallbackColor ?? scheme.primary;
    final initial = (name?.trim().isNotEmpty ?? false)
        ? name!.trim().characters.first.toUpperCase()
        : '?';
    final fallback = Container(
      width: radius * 2,
      height: radius * 2,
      alignment: Alignment.center,
      color: bg,
      child: Text(
        initial,
        style: TextStyle(
          color: bg.computeLuminance() > 0.5 ? Colors.black87 : Colors.white,
          fontWeight: FontWeight.bold,
          fontSize: radius * 0.9,
        ),
      ),
    );
    final image = imageFor(url);
    return Semantics(
      image: true,
      label: name == null ? 'Profil fotoğrafı' : '$name profil fotoğrafı',
      child: ClipOval(
        child: SizedBox(
          width: radius * 2,
          height: radius * 2,
          child: image == null
              ? fallback
              : Image(
                  image: image,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => fallback,
                  frameBuilder: (_, child, frame, sync) =>
                      frame == null && !sync ? fallback : child,
                ),
        ),
      ),
    );
  }
}

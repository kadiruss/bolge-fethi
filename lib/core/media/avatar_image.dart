import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Profil fotoğrafı boyutu (kare kenarı, piksel). DESIGN.md §8.
const avatarSize = 512;

/// Yüklenebilecek en büyük JPEG (bayt). DESIGN.md §8.
const maxAvatarBytes = 512 * 1024;

/// Ham resmi (JPEG/PNG/WebP/...) ortadan kare kırpar, [avatarSize]'a
/// küçültür ve JPEG (kalite 85, gerekirse daha düşük) olarak kodlar.
///
/// Çözülemeyen resimde veya sonuç [maxAvatarBytes]'ı aşarsa null döner.
/// CPU yoğun: arayüzde `compute(prepareAvatarJpeg, bytes)` ile çağırın.
Uint8List? prepareAvatarJpeg(Uint8List input) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(input);
  } catch (_) {
    return null;
  }
  if (decoded == null) return null;
  // EXIF yönünü uygula (telefon fotoğrafları yan dönük gelmesin).
  final oriented = img.bakeOrientation(decoded);
  final side = oriented.width < oriented.height
      ? oriented.width
      : oriented.height;
  final square = img.copyCrop(
    oriented,
    x: (oriented.width - side) ~/ 2,
    y: (oriented.height - side) ~/ 2,
    width: side,
    height: side,
  );
  final resized = side == avatarSize
      ? square
      : img.copyResize(
          square,
          width: avatarSize,
          height: avatarSize,
          interpolation: side > avatarSize
              ? img.Interpolation.average
              : img.Interpolation.linear,
        );
  for (final quality in const [85, 70, 55, 40]) {
    final jpeg = img.encodeJpg(resized, quality: quality);
    if (jpeg.length <= maxAvatarBytes) return jpeg;
  }
  return null;
}

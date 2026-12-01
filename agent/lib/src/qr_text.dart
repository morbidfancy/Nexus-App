import 'package:qr/qr.dart';

/// Renders [data] as a QR code using Unicode half blocks, two modules per
/// character row, with a quiet zone. Light modules are drawn as blocks, which
/// scans correctly on the usual dark terminal background.
String qrText(String data) {
  final code = QrCode(
    payload: QrPayload.fromString(data),
    errorCorrectLevel: QrErrorCorrectLevel.medium,
  );
  final image = QrImage(code);
  const quiet = 2;
  final size = image.moduleCount + quiet * 2;
  bool light(int x, int y) {
    final mx = x - quiet;
    final my = y - quiet;
    if (mx < 0 ||
        my < 0 ||
        mx >= image.moduleCount ||
        my >= image.moduleCount) {
      return true;
    }
    return !image.isDark(my, mx);
  }

  final out = StringBuffer();
  for (var y = 0; y < size; y += 2) {
    for (var x = 0; x < size; x++) {
      final top = light(x, y);
      final bottom = y + 1 < size ? light(x, y + 1) : true;
      out.write(
        top && bottom
            ? '█'
            : top
            ? '▀'
            : bottom
            ? '▄'
            : ' ',
      );
    }
    out.writeln();
  }
  return out.toString();
}

// Puts the pictures of a smoke run on a few sheets, four to a sheet, each
// with its file name. Looking at three sheets is quicker than opening twelve
// pictures. Open a single picture when a detail on a sheet is too small.
//
//   dart sheets.dart <folder with the pictures>
//
// Writes <folder>/sheets/sheet-01.png and so on. Run it from the TriOS repo,
// because it uses the project's `image` package.

// ignore_for_file: avoid_print

import 'dart:io';

import 'package:image/image.dart' as img;

const perRow = 2;
const perSheet = 4;
const labelHeight = 22;

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('usage: dart sheets.dart <folder with the pictures>');
    exit(64);
  }
  final folder = Directory(args[0]);
  if (!folder.existsSync()) {
    stderr.writeln('sheets: no folder ${folder.path}');
    exit(1);
  }
  final pictures =
      folder
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.png'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  if (pictures.isEmpty) {
    print('sheets: no pictures in ${folder.path}');
    return;
  }

  final out = Directory('${folder.path}${Platform.pathSeparator}sheets');
  if (out.existsSync()) out.deleteSync(recursive: true);
  out.createSync();

  for (var start = 0; start < pictures.length; start += perSheet) {
    final group = pictures.skip(start).take(perSheet).toList();
    final tiles = <img.Image>[];
    for (final file in group) {
      final picture = img.decodePng(file.readAsBytesSync());
      if (picture == null) continue;
      final small = img.copyResize(
        picture,
        width: picture.width ~/ perRow,
        interpolation: img.Interpolation.average,
      );
      final tile = img.Image(
        width: small.width,
        height: small.height + labelHeight,
      );
      img.fill(tile, color: img.ColorRgb8(0, 0, 0));
      img.drawString(
        tile,
        file.uri.pathSegments.last,
        font: img.arial14,
        x: 6,
        y: 4,
        color: img.ColorRgb8(255, 255, 255),
      );
      img.compositeImage(tile, small, dstX: 0, dstY: labelHeight);
      tiles.add(tile);
    }
    if (tiles.isEmpty) continue;

    final tileWidth = tiles.map((t) => t.width).reduce((a, b) => a > b ? a : b);
    final tileHeight = tiles
        .map((t) => t.height)
        .reduce((a, b) => a > b ? a : b);
    final rows = (tiles.length / perRow).ceil();
    final sheet = img.Image(
      width: tileWidth * (tiles.length < perRow ? tiles.length : perRow),
      height: tileHeight * rows,
    );
    img.fill(sheet, color: img.ColorRgb8(0, 0, 0));
    for (var i = 0; i < tiles.length; i++) {
      img.compositeImage(
        sheet,
        tiles[i],
        dstX: (i % perRow) * tileWidth,
        dstY: (i ~/ perRow) * tileHeight,
      );
    }
    final number = (start ~/ perSheet + 1).toString().padLeft(2, '0');
    final path = '${out.path}${Platform.pathSeparator}sheet-$number.png';
    File(path).writeAsBytesSync(img.encodePng(sheet));
    print(path);
  }
}

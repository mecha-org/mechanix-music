import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_music/core/services/artwork_store.dart';

const _png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3];
const _jpg = [0xFF, 0xD8, 0xFF, 0xE0, 4, 5, 6];

void main() {
  late Directory root;
  late ArtworkStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('artwork_store_test');
    // Not created yet: the store creates it.
    store = ArtworkStore(directory: Directory('${root.path}/art'));
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('saves a cover named by the SHA-1 of its bytes', () async {
    final key = await store.save(_jpg);

    expect(key, '${sha1.convert(_jpg)}.jpg');
    expect(store.fileFor(key!).readAsBytesSync(), _jpg);
  });

  test('the same cover is saved once, under one key', () async {
    final first = await store.save(_png);
    final second = await store.save(List.of(_png));

    expect(second, first);
    expect(store.fileFor(second!).readAsBytesSync(), _png);
    expect(store.directory.listSync(), hasLength(1));
  });

  test('saving a cover again marks it used', () async {
    final key = await store.save(_png);
    final file = store.fileFor(key!)
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));

    await store.save(_png);

    expect(
      DateTime.now().difference(file.lastModifiedSync()),
      lessThan(const Duration(hours: 1)),
    );
  });

  test('two saves of the same cover at once both succeed', () async {
    final keys = await Future.wait([store.save(_jpg), store.save(_jpg)]);

    expect(keys, ['${sha1.convert(_jpg)}.jpg', '${sha1.convert(_jpg)}.jpg']);
    // No temporary files left behind.
    expect(store.directory.listSync(), hasLength(1));
  });

  test('different covers get different keys', () async {
    expect(await store.save(_png), isNot(await store.save(_jpg)));
  });

  test('the extension follows the image type', () {
    expect(ArtworkStore.extensionOf(_png), '.png');
    expect(ArtworkStore.extensionOf(_jpg), '.jpg');
    expect(ArtworkStore.extensionOf(const [1, 2, 3]), '.img');
  });

  test('no bytes, no cover', () async {
    expect(await store.save(const []), isNull);
    expect(store.directory.existsSync(), isFalse);
  });

  test('a key never leaves the folder', () {
    expect(store.fileFor('../x.jpg').parent.path, store.directory.path);
  });

  group('removeUnused', () {
    File old(String name) => File('${store.directory.path}/$name')
      ..writeAsBytesSync([1])
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));

    setUp(() => store.directory.createSync(recursive: true));

    test('deletes old covers no song uses, keeps the others', () async {
      final used = old('used.jpg');
      final unused = old('unused.png');
      final leftover = old('x.jpg.123-ab.tmp');

      expect(await store.removeUnused({'used.jpg'}), 2);

      expect(used.existsSync(), isTrue);
      expect(unused.existsSync(), isFalse);
      expect(leftover.existsSync(), isFalse);
    });

    test('keeps unused covers saved recently', () async {
      final key = await store.save(_jpg);

      expect(await store.removeUnused({}), 0);
      expect(store.fileFor(key!).existsSync(), isTrue);
    });

    test('does nothing without a cover folder', () async {
      store.directory.deleteSync(recursive: true);

      expect(await store.removeUnused({}), 0);
    });
  });
}

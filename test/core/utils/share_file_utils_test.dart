import 'dart:io';

import 'package:collections/core/utils/share_file_utils.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');

  late Directory tempRoot;
  late List<MethodCall> shareCalls;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('share_file_utils_test_');
    shareCalls = [];

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathProviderChannel, (call) async {
      if (call.method == 'getTemporaryDirectory') {
        return tempRoot.path;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(shareChannel, (call) async {
      shareCalls.add(call);
      return '';
    });
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathProviderChannel, null);
    messenger.setMockMethodCallHandler(shareChannel, null);
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  group('shareBinaryFile', () {
    test('writes bytes, sanitizes fileName, forwards mimeType/text/subject/origin', () async {
      final bytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);

      await shareBinaryFile(
        bytes: bytes,
        fileName: 'nested/../statement:goa?.png',
        mimeType: '  image/png  ',
        text: 'Goa Trip statement',
        subject: 'Statement for Rahul',
        sharePositionOrigin: const Rect.fromLTWH(10, 20, 100, 40),
      );

      expect(shareCalls, hasLength(1));
      final call = shareCalls.single;
      expect(call.method, 'share');

      final args = Map<Object?, Object?>.from(call.arguments as Map);
      final paths = (args['paths'] as List).cast<String>();
      final mimeTypes = (args['mimeTypes'] as List).cast<String>();

      expect(paths, hasLength(1));
      expect(p.isWithin(tempRoot.path, paths.single), isTrue);
      expect(p.basename(paths.single), 'statement_goa_.png');
      expect(await File(paths.single).readAsBytes(), bytes);
      expect(mimeTypes, ['image/png']);
      expect(args['text'], 'Goa Trip statement');
      expect(args['subject'], 'Statement for Rahul');
      expect(args['originX'], 10.0);
      expect(args['originY'], 20.0);
      expect(args['originWidth'], 100.0);
      expect(args['originHeight'], 40.0);
    });

    test('omits blank text/subject and falls back for invalid filename', () async {
      final bytes = Uint8List.fromList([10, 20, 30]);

      await shareBinaryFile(
        bytes: bytes,
        fileName: '...',
        text: '   ',
        subject: '',
      );

      expect(shareCalls, hasLength(1));
      final args = Map<Object?, Object?>.from(shareCalls.single.arguments as Map);
      final paths = (args['paths'] as List).cast<String>();

      expect(p.basename(paths.single), startsWith('collections_backup_'));
      expect(p.basename(paths.single), endsWith('.bin'));
      expect(args.containsKey('text'), isFalse);
      expect(args.containsKey('subject'), isFalse);
    });
  });

  group('shareBinaryFiles', () {
    test('writes multiple files into one share directory and shares them together', () async {
      final page1 = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1]);
      final page2 = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 2]);
      final page3 = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 3]);

      await shareBinaryFiles(
        files: [
          (bytes: page1, fileName: 'goa_rahul_p1_of_3.png', mimeType: 'image/png'),
          (bytes: page2, fileName: 'bad/../goa:rahul?.png', mimeType: ' image/png '),
          (bytes: page3, fileName: 'bad/../goa:rahul?.png', mimeType: null),
        ],
        text: 'Goa Trip statement (3 pages)',
        subject: 'Statement for Rahul',
        sharePositionOrigin: const Rect.fromLTWH(5, 10, 80, 30),
      );

      expect(shareCalls, hasLength(1));
      final args = Map<Object?, Object?>.from(shareCalls.single.arguments as Map);
      final paths = (args['paths'] as List).cast<String>();
      final mimeTypes = (args['mimeTypes'] as List).cast<String>();

      expect(paths, hasLength(3));
      final parentDir = p.dirname(paths[0]);
      expect(p.basename(parentDir), startsWith('collections_share_'));
      expect(p.dirname(paths[1]), parentDir);
      expect(p.dirname(paths[2]), parentDir);
      expect(p.basename(paths[0]), 'goa_rahul_p1_of_3.png');
      expect(p.basename(paths[1]), 'goa_rahul_.png');
      expect(p.basename(paths[2]), 'goa_rahul__1.png');
      expect(await File(paths[0]).readAsBytes(), page1);
      expect(await File(paths[1]).readAsBytes(), page2);
      expect(await File(paths[2]).readAsBytes(), page3);
      expect(mimeTypes[0], 'image/png');
      expect(mimeTypes[1], 'image/png');
      expect(args['text'], 'Goa Trip statement (3 pages)');
      expect(args['subject'], 'Statement for Rahul');
      expect(args['originX'], 5.0);
      expect(args['originY'], 10.0);
      expect(args['originWidth'], 80.0);
      expect(args['originHeight'], 30.0);
    });

    test('throws ArgumentError when files list is empty', () async {
      await expectLater(
        () => shareBinaryFiles(files: const []),
        throwsA(isA<ArgumentError>()),
      );
      expect(shareCalls, isEmpty);
    });
  });

  group('sharePlainText', () {
    test('shares text and normalizes blank subject', () async {
      await sharePlainText(
        text: 'Rahul pays Anish ₹2,400 (anish@upi)',
        subject: 'Settlement',
        sharePositionOrigin: const Rect.fromLTWH(0, 0, 50, 50),
      );

      await sharePlainText(
        text: 'All settled!',
        subject: '   ',
      );

      expect(shareCalls, hasLength(2));

      final first = Map<Object?, Object?>.from(shareCalls[0].arguments as Map);
      expect(first['text'], 'Rahul pays Anish ₹2,400 (anish@upi)');
      expect(first['subject'], 'Settlement');
      expect(first['originWidth'], 50.0);
      expect(first.containsKey('paths'), isFalse);

      final second = Map<Object?, Object?>.from(shareCalls[1].arguments as Map);
      expect(second['text'], 'All settled!');
      expect(second.containsKey('subject'), isFalse);
    });
  });
}

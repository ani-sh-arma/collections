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

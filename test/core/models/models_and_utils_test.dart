import 'package:collections/core/models/model_helpers.dart';
import 'package:collections/core/models/v2_models.dart';
import 'package:collections/core/sync/sync_types.dart';
import 'package:collections/core/utils/csv_exporter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final baseSync = SyncMetadata.initial(nowMs: 1735689600000);

  group('PersonSpaceBalance & PersonCrossSpaceBalance', () {
    test('serializes currencyCode with default, trim, and empty fallback', () {
      const balance = PersonSpaceBalance(
        spaceId: 's1',
        spaceTitle: 'Trip',
        netMinor: 5000,
      );
      expect(balance.currencyCode, 'INR');
      expect(balance.toJson()['currencyCode'], 'INR');

      final usd = balance.copyWith(currencyCode: 'USD');
      expect(usd.currencyCode, 'USD');
      expect(PersonSpaceBalance.fromJson(usd.toJson()), usd);

      expect(
        PersonSpaceBalance.fromJson({
          'spaceId': 's2',
          'spaceTitle': 'EU',
          'netMinor': 200,
          'currencyCode': '  eur  ',
        }).currencyCode,
        'EUR',
      );
      expect(
        PersonSpaceBalance.fromJson({
          'spaceId': 's3',
          'spaceTitle': 'Blank',
          'netMinor': 100,
          'currencyCode': '   ',
        }).currencyCode,
        'INR',
      );
    });

    test('computes totalsByCurrencyMinor, isSettled, and hasMultipleCurrencies', () {
      final person = Person(id: 'p1', name: 'Alice', sync: baseSync);
      final cross = PersonCrossSpaceBalance(
        person: person,
        totalNetMinor: 0,
        breakdown: const [
          PersonSpaceBalance(
            spaceId: 's1',
            spaceTitle: 'USD Trip 1',
            netMinor: 500,
            currencyCode: 'usd',
          ),
          PersonSpaceBalance(
            spaceId: 's2',
            spaceTitle: 'INR Trip 1',
            netMinor: -200,
            currencyCode: 'INR',
          ),
          PersonSpaceBalance(
            spaceId: 's3',
            spaceTitle: 'INR Trip 2',
            netMinor: 200,
            currencyCode: ' inr ',
          ),
          PersonSpaceBalance(
            spaceId: 's4',
            spaceTitle: 'EUR Trip',
            netMinor: -300,
            currencyCode: 'EUR',
          ),
        ],
      );

      expect(cross.totalsByCurrencyMinor, {'EUR': -300, 'USD': 500});
      expect(cross.totalsByCurrencyMinor.keys.toList(), ['EUR', 'USD']);
      expect(cross.isSettled, isFalse);
      expect(cross.hasMultipleCurrencies, isTrue);

      final settled = PersonCrossSpaceBalance(
        person: person,
        totalNetMinor: 0,
        breakdown: const [
          PersonSpaceBalance(
            spaceId: 's1',
            spaceTitle: 'A',
            netMinor: 100,
            currencyCode: 'INR',
          ),
          PersonSpaceBalance(
            spaceId: 's2',
            spaceTitle: 'B',
            netMinor: -100,
            currencyCode: 'INR',
          ),
        ],
      );
      expect(settled.totalsByCurrencyMinor, isEmpty);
      expect(settled.isSettled, isTrue);
      expect(settled.hasMultipleCurrencies, isFalse);
    });
  });

  group('Model JSON & copyWith fixes', () {
    test('SheetCell.copyWith accepts int for valueNumber without TypeError', () {
      final cell = SheetCell(
        id: 'c1',
        rowId: 'r1',
        columnId: 'col1',
        valueNumber: 1.5,
        sync: baseSync,
      );
      final updated = cell.copyWith(valueNumber: 5);
      expect(updated.valueNumber, 5.0);
      expect(updated.valueNumber, isA<double>());
      expect(updated.copyWith(valueNumber: null).valueNumber, isNull);
    });

    test('LedgerTransaction.fromJson falls back to SplitMode.none and trims currency', () {
      final tx = LedgerTransaction.fromJson({
        'id': 't1',
        'spaceId': 's1',
        'title': 'Coffee',
        'amountMinor': 25000,
        'currencyCode': '   ',
        'occurredAtMs': 1735689600000,
        ...baseSync.toJson(),
      });
      expect(tx.splitMode, SplitMode.none);
      expect(tx.currencyCode, 'INR');
    });

    test('Space.fromJson trims empty currencyCode to INR', () {
      final space = Space.fromJson({
        'id': 's1',
        'title': 'Home',
        'kind': 'personal',
        'currencyCode': '  ',
        'dateMs': 1735689600000,
        ...baseSync.toJson(),
      });
      expect(space.currencyCode, 'INR');
    });

    test('model_helpers reject non-finite numbers', () {
      expect(jsonInt({'n': double.nan}, 'n', 7), 7);
      expect(jsonInt({'n': double.infinity}, 'n', 7), 7);
      expect(jsonNullableInt({'n': double.nan}, 'n'), isNull);
      expect(jsonNullableInt({'n': double.negativeInfinity}, 'n'), isNull);
      expect(
        jsonStringIntMap({'m': {'ok': 4.0, 'bad': double.nan}}, 'm'),
        {'ok': 4},
      );
    });
  });

  group('CsvExporter hardening', () {
    test('neutralizes formula injection while preserving negative numbers and currencies', () {
      final space = Space(
        id: 's1',
        title: 'Audit',
        kind: SpaceKind.collection,
        currencyCode: 'INR',
        dateMs: 1735689600000,
        sync: baseSync,
      );
      final data = SheetData(
        columns: [
          SheetColumn(
            id: 'col_text',
            spaceId: 's1',
            key: 'note',
            label: '=SUM(A1:A2)',
            type: SheetColumnType.text,
            position: 0,
            sync: baseSync,
          ),
          SheetColumn(
            id: 'col_num',
            spaceId: 's1',
            key: 'qty',
            label: 'Qty',
            type: SheetColumnType.number,
            position: 1,
            sync: baseSync,
          ),
          SheetColumn(
            id: 'col_amt',
            spaceId: 's1',
            key: 'amt',
            label: 'Amount',
            type: SheetColumnType.currency,
            position: 2,
            sync: baseSync,
          ),
          SheetColumn(
            id: 'col_date',
            spaceId: 's1',
            key: 'dt',
            label: 'Date',
            type: SheetColumnType.date,
            position: 3,
            sync: baseSync,
          ),
        ],
        rows: [
          SheetRow(
            id: 'r1',
            spaceId: 's1',
            personId: 'p1',
            position: 1,
            sync: baseSync,
          ),
        ],
        cells: [
          SheetCell(
            id: 'ce1',
            rowId: 'r1',
            columnId: 'col_text',
            valueText: '=cmd|calc!A0',
            sync: baseSync,
          ),
          SheetCell(
            id: 'ce2',
            rowId: 'r1',
            columnId: 'col_num',
            valueNumber: -42.0,
            sync: baseSync,
          ),
          SheetCell(
            id: 'ce3',
            rowId: 'r1',
            columnId: 'col_amt',
            valueMinor: -50000,
            sync: baseSync,
          ),
          SheetCell(
            id: 'ce4',
            rowId: 'r1',
            columnId: 'col_date',
            valueMinor: 99999999999999999, // Out of DateTime epoch range
            sync: baseSync,
          ),
        ],
      );
      final person = Person(id: 'p1', name: '+Evil', sync: baseSync);

      final csv = CsvExporter.exportSheetToCsv(
        space: space,
        data: data,
        peopleById: {'p1': person},
      );
      expect(
        csv,
        "'=SUM(A1:A2),Qty,Amount,Date,Person,Status\r\n"
        "'=cmd|calc!A0,-42,-₹500,,'+Evil,Unpaid",
      );

      // int64 min epoch must not throw via .abs() overflow.
      final intMinData = SheetData(
        columns: data.columns,
        rows: data.rows,
        cells: [
          SheetCell(
            id: 'ce_min_date',
            rowId: 'r1',
            columnId: 'col_date',
            valueMinor: -9223372036854775808,
            sync: baseSync,
          ),
        ],
      );
      final intMinCsv = CsvExporter.exportSheetToCsv(
        space: space,
        data: intMinData,
        peopleById: {'p1': person},
      );
      expect(
        intMinCsv,
        "'=SUM(A1:A2),Qty,Amount,Date,Person,Status\r\n"
        ",,,, '+Evil,Unpaid".replaceFirst(' ', ''),
      );
    });
  });
}

import 'package:fake_async/fake_async.dart';
import 'package:flutter_run/src/dap/launch_rewriter.dart';
import 'package:flutter_run/src/dap/output_colors.dart';
import 'package:flutter_run/src/dap/proxy.dart';
import 'package:test/test.dart';

import 'proxy_support.dart';

const String red = '\x1b[31m';
const String yellow = '\x1b[33m';
const String dim = '\x1b[2m';
const String reset = '\x1b[0m';

Map<String, Object?> output(String text, [String? category = 'stdout']) => {
  'seq': 1,
  'type': 'event',
  'event': 'output',
  'body': <String, Object?>{'category': ?category, 'output': text},
};

String textOf(Map<String, Object?> event) =>
    (event['body']! as Map)['output']! as String;

void main() {
  group('OutputColorizer', () {
    late OutputColorizer c;
    setUp(() => c = OutputColorizer());

    String color(String text, [String? category = 'stdout']) =>
        textOf(c.apply(output(text, category)));

    test('colours logcat lines by level', () {
      expect(
        color('E/Camera( 9555): failed\n'),
        '${red}E/Camera( 9555): failed$reset\n',
      );
      expect(
        color('F/libc (123): abort\n'),
        '${red}F/libc (123): abort$reset\n',
      );
      expect(
        color('W/Flash( 9555): none\n'),
        '${yellow}W/Flash( 9555): none$reset\n',
      );
      expect(
        color('D/CXCP    ( 9555): x\n'),
        '${dim}D/CXCP    ( 9555): x$reset\n',
      );
      expect(color('V/Tag(1): x\n'), '${dim}V/Tag(1): x$reset\n');
    });

    test('leaves info lines and plain text alone', () {
      final event = output('I/flutter ( 9555): hello\nReloaded 3 libraries\n');
      expect(c.apply(event), same(event));
    });

    test('colours each line of a multi-line event on its own', () {
      expect(
        color('D/A(1): a\nplain\nE/B(1): b\n'),
        '${dim}D/A(1): a$reset\nplain\n${red}E/B(1): b$reset\n',
      );
    });

    test('keeps \\r\\n endings outside the colour', () {
      expect(color('E/A(1): a\r\n'), '${red}E/A(1): a$reset\r\n');
    });

    test('a line split across events keeps its colour', () {
      expect(color('E/A(1): fir'), '${red}E/A(1): fir$reset');
      expect(color('st half\nnext\n'), '${red}st half$reset\nnext\n');
    });

    test('colours a whole Flutter error block red', () {
      final block = [
        '══╡ EXCEPTION CAUGHT BY WIDGETS LIBRARY ╞═════',
        'The following assertion was thrown:',
        '',
        '#0      main (package:app/main.dart:3:3)',
        '═══════════════════════════════════════════',
      ];
      expect(
        color('${block.join('\n')}\nafter\n', 'stderr'),
        '${block.map((l) => l.isEmpty ? l : '$red$l$reset').join('\n')}\n'
        '${red}after$reset\n',
      );
      // After the closing rule, stdout is plain again.
      final event = output('after\n');
      expect(c.apply(event), same(event));
    });

    test('recognises the short error header and logcat-prefixed blocks', () {
      expect(
        color('════════ Exception caught by rendering library ═════\nx\n'),
        startsWith(red),
      );
      expect(color('more\n'), startsWith(red));
      expect(color('════════════════════\n'), startsWith(red));
      expect(color('plain\n'), 'plain\n');
      expect(
        color('I/flutter ( 1): ══╡ EXCEPTION CAUGHT BY X ╞══\n'),
        startsWith(red),
      );
      expect(color('I/flutter ( 1): detail\n'), startsWith(red));
      expect(color('I/flutter ( 1): ══════════════\n'), startsWith(red));
      expect(color('I/flutter ( 1): done\n'), 'I/flutter ( 1): done\n');
      expect(
        color('Another exception was thrown: oops\n'),
        '${red}Another exception was thrown: oops$reset\n',
      );
    });

    test('stderr is red, stdout and console are not', () {
      expect(color('boom\n', 'stderr'), '${red}boom$reset\n');
      expect(color('boom\n', 'console'), 'boom\n');
      expect(color('boom\n', null), 'boom\n');
    });

    test('leaves text with its own colour codes alone', () {
      final event = output('\x1b[36m[flutter_run] Hi\x1b[0m\n', 'stderr');
      expect(c.apply(event), same(event));
    });

    test('ignores other categories, other events and when disabled', () {
      final telemetry = output('E/A(1): a\n', 'telemetry');
      expect(c.apply(telemetry), same(telemetry));
      final stopped = {
        'type': 'event',
        'event': 'stopped',
        'body': <String, Object?>{},
      };
      expect(c.apply(stopped), same(stopped));
      c.enabled = false;
      final event = output('E/A(1): a\n');
      expect(c.apply(event), same(event));
    });

    test('keeps the other body fields', () {
      final event = output('E/A(1): a\n');
      (event['body']! as Map)['line'] = 4;
      final body = c.apply(event)['body']! as Map;
      expect(body['line'], 4);
      expect(body['category'], 'stdout');
    });

    test('readSetting', () {
      expect(OutputColorizer.readSetting(null), isTrue);
      expect(OutputColorizer.readSetting(true), isTrue);
      expect(OutputColorizer.readSetting(false), isFalse);
      expect(OutputColorizer.readSetting('no'), isNull);
    });
  });

  group('proxy output colour', () {
    void launchAndEmit(Harness h, FakeAsync fa, Map<String, Object?> args) {
      h.request(1, 'launch', args);
      fa.flushMicrotasks();
      h.adapter.event('output', {
        'category': 'stdout',
        'output': 'E/A(1): a\n',
      });
      fa.flushMicrotasks();
    }

    test('is on by default', () {
      fakeAsync((fa) {
        final h = Harness();
        launchAndEmit(h, fa, {});
        expect(h.client.outputs.last, '${red}E/A(1): a$reset\n');
      });
    });

    test('colorOutput false turns it off', () {
      fakeAsync((fa) {
        final h = Harness();
        launchAndEmit(h, fa, {'colorOutput': false});
        expect(h.client.outputs.last, 'E/A(1): a\n');
        expect(
          h.adapter.lastRequest('launch')['arguments'],
          isNot(contains('colorOutput')),
        );
      });
    });

    test('NO_COLOR wins over colorOutput true', () {
      fakeAsync((fa) {
        final h = Harness(
          options: const ProxyOptions(
            kind: DapKind.flutter,
            colorOutput: false,
          ),
        );
        launchAndEmit(h, fa, {'colorOutput': true});
        expect(h.client.outputs.last, 'E/A(1): a\n');
      });
    });

    test('a non-boolean colorOutput is ignored with a warning', () {
      fakeAsync((fa) {
        final h = Harness();
        launchAndEmit(h, fa, {'colorOutput': 'yes'});
        expect(
          h.client.outputs,
          contains(contains('Ignored colorOutput: expected true or false.')),
        );
        expect(h.client.outputs.last, '${red}E/A(1): a$reset\n');
      });
    });
  });
}

import 'messages.dart';

const String _red = '\x1b[31m';
const String _yellow = '\x1b[33m';
const String _dim = '\x1b[2m';
const String _reset = '\x1b[0m';

/// Adds ANSI colour to the app's output in the debug console.
///
/// The Flutter debug adapter sends logcat lines, Flutter errors and stderr as
/// plain text, and Zed's console renders ANSI, so colour is added here, on
/// the way through. Colour only highlights: the words are never changed.
class OutputColorizer {
  OutputColorizer({this.enabled = true});

  /// Off when `NO_COLOR` is set or the launch entry has `colorOutput: false`.
  bool enabled;

  /// Per category: the colour of a line that has not ended yet, so the rest
  /// of it (sent in a later event) gets the same colour. Null when the last
  /// output of that category ended a line.
  final Map<String, String?> _openLine = {};

  /// Per category: inside a Flutter error block (between its two `═` rules).
  final Map<String, bool> _inErrorBlock = {};

  static const Set<String> _categories = {'console', 'stdout', 'stderr'};

  /// The value of `colorOutput` in the launch entry, or null when it is set
  /// to something other than a boolean (the caller warns).
  static bool? readSetting(Object? value) => switch (value) {
    null => true,
    final bool b => b,
    _ => null,
  };

  /// The `output` event [event] with colour added, or [event] itself when
  /// nothing changes.
  DapJson apply(DapJson event) {
    if (!enabled || event['event'] != 'output') return event;
    final body = event['body'];
    if (body is! Map) return event;
    final text = body['output'];
    if (text is! String || text.isEmpty) return event;
    final rawCategory = body['category'];
    final category = rawCategory is String ? rawCategory : 'console';
    if (!_categories.contains(category)) return event;

    final colored = _colorText(text, category);
    if (colored == text) return event;
    return <String, Object?>{
      ...event,
      'body': <String, Object?>{
        ...body.cast<String, Object?>(),
        'output': colored,
      },
    };
  }

  String _colorText(String text, String category) {
    final out = StringBuffer();
    var start = 0;
    while (start < text.length) {
      final newline = text.indexOf('\n', start);
      final end = newline < 0 ? text.length : newline;
      // A trailing `\r` stays outside the colour so `\r\n` endings survive.
      var contentEnd = end;
      if (newline >= 0 && contentEnd > start && text[contentEnd - 1] == '\r') {
        contentEnd--;
      }
      final line = text.substring(start, contentEnd);
      final continues = _openLine.containsKey(category);
      final color = continues
          ? _openLine[category]
          : _lineColor(line, category);
      out.write(_wrap(line, color));
      out.write(text.substring(contentEnd, end));
      if (newline < 0) {
        _openLine[category] = color;
        break;
      }
      _openLine.remove(category);
      out.write('\n');
      start = newline + 1;
    }
    return out.toString();
  }

  String? _lineColor(String line, String category) {
    // Text that brings its own colour (our notices, package:logger) is
    // left as it is.
    if (line.contains('\x1b[')) return null;
    if (_inErrorBlock[category] ?? false) {
      if (_errorRule.hasMatch(line)) _inErrorBlock[category] = false;
      return _red;
    }
    if (_errorStart.hasMatch(line)) {
      _inErrorBlock[category] = true;
      return _red;
    }
    if (_anotherException.hasMatch(line)) return _red;
    final logcat = _logcat.firstMatch(line);
    if (logcat != null) {
      return switch (logcat.group(1)) {
        'E' || 'F' => _red,
        'W' => _yellow,
        'V' || 'D' => _dim,
        _ => null,
      };
    }
    if (category == 'stderr') return _red;
    return null;
  }

  static String _wrap(String line, String? color) =>
      color == null || line.trim().isEmpty ? line : '$color$line$_reset';

  /// `D/Tag( 1234): message`, the threadtime-less logcat format Flutter
  /// prints, with an optional leading space before the pid.
  static final RegExp _logcat = RegExp(r'^([VDIWEF])/[^(]*\(\s*\d+\):');

  /// The first line of a Flutter error report, in both forms Flutter prints.
  static final RegExp _errorStart = RegExp(
    r'^(?:I/flutter \(\s*\d+\): )?(?:══╡ EXCEPTION CAUGHT BY |═+ Exception caught by )',
  );

  /// The rule made only of `═` that closes a Flutter error report.
  static final RegExp _errorRule = RegExp(
    r'^(?:I/flutter \(\s*\d+\): )?═{8,}\s*$',
  );

  static final RegExp _anotherException = RegExp(
    r'^(?:I/flutter \(\s*\d+\): )?Another exception was thrown:',
  );
}

import 'dart:math' as math;
import 'dart:typed_data';

/// tinyfix (MIT, Caleb Fahlgren) run in plain Dart: two small GRUs read the
/// words on each side of a gap and score the words that could fill it.
///
/// The weights come from `tool/typo_eval/convert_model.py`, which copies them
/// out of the published ONNX file unchanged.
class TypoModel {
  TypoModel._(this._embedding, this._bias, this._left, this._right, this._mix, this._project);

  static const leftWindow = 16;
  static const rightWindow = 4;
  static const _embeddingSize = 64;
  static const _hidden = 256;

  factory TypoModel.parse(ByteData data) {
    final reader = _WeightReader(data);
    final embedding = reader.table(_embeddingSize);
    final bias = reader.table(1);
    _Gru gru() => _Gru(
      reader.layer(_embeddingSize + _hidden, _hidden),
      reader.layer(_embeddingSize + _hidden, _hidden),
      reader.layer(_embeddingSize, _hidden),
      reader.layer(_hidden, _hidden),
    );
    final left = gru();
    final right = gru();
    return TypoModel._(
      embedding,
      bias,
      left,
      right,
      reader.layer(2 * _hidden, _hidden),
      reader.layer(_hidden, _embeddingSize),
    );
  }

  final _Table _embedding;
  final _Table _bias;
  final _Gru _left;
  final _Gru _right;
  final _Layer _mix;
  final _Layer _project;

  /// Scores each of [candidates] in the gap. The first one is the typed word.
  /// [pause] runs between words so a long score never holds up a frame.
  Future<List<double>> score({
    required List<int> left,
    required List<int> right,
    required List<int> candidates,
    Future<void> Function()? pause,
  }) async {
    final context = Float32List(2 * _hidden);
    final leftState = Float32List.sublistView(context, 0, _hidden);
    final rightState = Float32List.sublistView(context, _hidden);
    final word = Float32List(_embeddingSize);
    for (final (gru, state, ids) in [(_left, leftState, left), (_right, rightState, right)]) {
      for (final id in ids) {
        _embedding.read(id, word);
        gru.step(word, state);
        if (pause != null) await pause();
      }
    }
    final mixed = Float32List(_hidden);
    _mix.apply(context, mixed);
    for (var i = 0; i < _hidden; i++) {
      mixed[i] = _tanh(mixed[i]);
    }
    final summary = Float32List(_embeddingSize);
    _project.apply(mixed, summary);
    return [
      for (final (index, id) in candidates.indexed)
        _embedding.dot(id, summary) + _bias.value(id) + (index == 0 ? _typedBonus : 0),
    ];
  }

  late final double _typedBonus = _bias.extra;
}

class _Gru {
  _Gru(this._reset, this._update, this._input, this._state);

  final _Layer _reset;
  final _Layer _update;
  final _Layer _input;
  final _Layer _state;

  final _joined = Float32List(TypoModel._embeddingSize + TypoModel._hidden);
  final _resetOut = Float32List(TypoModel._hidden);
  final _updateOut = Float32List(TypoModel._hidden);
  final _inputOut = Float32List(TypoModel._hidden);
  final _stateOut = Float32List(TypoModel._hidden);

  void step(Float32List word, Float32List state) {
    _joined.setAll(0, word);
    _joined.setAll(word.length, state);
    _reset.apply(_joined, _resetOut);
    _update.apply(_joined, _updateOut);
    _input.apply(word, _inputOut);
    _state.apply(state, _stateOut);
    for (var i = 0; i < state.length; i++) {
      final keep = _sigmoid(_updateOut[i]);
      final proposal = _tanh(_inputOut[i] + _sigmoid(_resetOut[i]) * _stateOut[i]);
      state[i] = (1 - keep) * proposal + keep * state[i];
    }
  }
}

/// `values × weights + bias`, with 8-bit weights stored one output per row.
class _Layer {
  _Layer(this._weights, this._zero, this._scale, this._bias, this._inputs);

  final Uint8List _weights;
  final int _zero;
  final double _scale;
  final Float32List _bias;
  final int _inputs;

  void apply(Float32List values, Float32List out) {
    var total = 0.0;
    for (var i = 0; i < _inputs; i++) {
      total += values[i];
    }
    var at = 0;
    for (var row = 0; row < out.length; row++) {
      var a = 0.0, b = 0.0, c = 0.0, d = 0.0;
      for (var i = 0; i < _inputs; i += 4, at += 4) {
        a += values[i] * _weights[at];
        b += values[i + 1] * _weights[at + 1];
        c += values[i + 2] * _weights[at + 2];
        d += values[i + 3] * _weights[at + 3];
      }
      out[row] = (a + b + c + d - total * _zero) * _scale + _bias[row];
    }
  }
}

class _Table {
  _Table(this._values, this._zero, this._scale, this._width, this.extra);

  final Uint8List _values;
  final int _zero;
  final double _scale;
  final int _width;
  final double extra;

  double value(int row) => (_values[row * _width] - _zero) * _scale;

  void read(int row, Float32List out) {
    for (var i = 0; i < _width; i++) {
      out[i] = (_values[row * _width + i] - _zero) * _scale;
    }
  }

  double dot(int row, Float32List other) {
    var sum = 0.0;
    for (var i = 0; i < _width; i++) {
      sum += (_values[row * _width + i] - _zero) * other[i];
    }
    return sum * _scale;
  }
}

/// Reads the sections in the order `convert_model.py` wrote them: a scale, a
/// zero point and a float count, the floats, then the 8-bit values.
class _WeightReader {
  _WeightReader(this._data);

  final ByteData _data;
  int _at = 0;

  ({double scale, int zero, Float32List floats}) _header() {
    final scale = _data.getFloat32(_at, Endian.little);
    final zero = _data.getInt32(_at + 4, Endian.little);
    final count = _data.getInt32(_at + 8, Endian.little);
    _at += 12;
    final floats = Float32List(count);
    for (var i = 0; i < count; i++, _at += 4) {
      floats[i] = _data.getFloat32(_at, Endian.little);
    }
    return (scale: scale, zero: zero, floats: floats);
  }

  Uint8List _bytes(int count) {
    final bytes = _data.buffer.asUint8List(_data.offsetInBytes + _at, count);
    _at += count;
    return bytes;
  }

  _Layer layer(int inputs, int outputs) {
    final head = _header();
    return _Layer(_bytes(inputs * outputs), head.zero, head.scale, head.floats, inputs);
  }

  _Table table(int width) {
    final head = _header();
    return _Table(_bytes(20000 * width), head.zero, head.scale, width, head.floats.first);
  }
}

double _sigmoid(double x) => 1 / (1 + math.exp(-x));

double _tanh(double x) {
  if (x > 9) return 1;
  if (x < -9) return -1;
  final e = math.exp(2 * x);
  return (e - 1) / (e + 1);
}

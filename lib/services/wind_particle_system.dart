import 'dart:math';
import 'dart:typed_data';

import 'wind_particle.dart';

/// Wind particle simulation with a guaranteed-uniform density.
///
/// Why this cannot cluster
/// -----------------------
/// * The field is a *toroid* a little larger than the screen
///   (`margin` px on every side). Particles that leave one side re-enter on the
///   opposite side, so nothing ever accumulates at an edge.
/// * The whole field advects as one rigid sheet ([_offX]/[_offY]); particles
///   never move relative to each other, so they can't bunch up or drift apart.
/// * Every particle owns one cell of a stratified jittered grid (in the sheet's
///   own frame). When its lifetime ends it respawns at a fresh random jitter
///   *inside its own cell* — fully faded out, so the jump is invisible.
///   Density in the sheet frame is therefore exactly one particle per cell
///   forever, which is statistically uniform on screen.
/// * Initial ages are staggered over `0..maxAge`, so frame 1 is already a
///   balanced field (no warm-up).
///
/// Everything is stored in preallocated typed arrays; [advance] allocates
/// nothing.
class WindParticleSystem {
  /// Particles are spaced on a grid of roughly this cell size (px).
  final double cellSize;

  /// Upper bound on the particle count (cell size grows to respect it).
  final int maxParticles;

  /// Extra off-screen border (px). Must exceed the longest trail.
  final double margin;

  final double minLife;
  final double maxLife;

  final Random _rng;

  double _width = 0;
  double _height = 0;
  double _tw = 0; // torus width
  double _th = 0; // torus height
  int _cols = 0;
  int _rows = 0;
  double _cw = 0;
  double _ch = 0;

  int _count = 0;
  Float64List _fx = Float64List(0); // position in the sheet frame
  Float64List _fy = Float64List(0);
  Float64List _x = Float64List(0); // screen position (head)
  Float64List _y = Float64List(0);
  Float64List _age = Float64List(0);
  Float64List _life = Float64List(0);

  double _offX = 0;
  double _offY = 0;
  double _dirX = 1;
  double _dirY = 0;
  double _vx = 0;
  double _vy = 0;
  double _trailLength = 0;

  WindParticleSystem({
    this.cellSize = 46,
    this.maxParticles = 900,
    this.margin = 100,
    this.minLife = 2.6,
    this.maxLife = 4.6,
    Random? random,
  }) : _rng = random ?? Random();

  int get count => _count;
  double get width => _width;
  double get height => _height;
  bool get isSeeded => _count > 0;

  /// Unit direction of travel and trail length of the current motion.
  double get dirX => _dirX;
  double get dirY => _dirY;
  double get trailLength => _trailLength;

  /// Screen-space head position of particle [i] (may be up to [margin] px
  /// outside the viewport).
  double x(int i) => _x[i];
  double y(int i) => _y[i];

  /// Normalised age 0..1 of particle [i].
  double t(int i) => _age[i] / _life[i];

  /// Current alpha (0..1) of particle [i] from the fade-in/out envelope.
  double alpha(int i) => windAlphaEnvelope(_age[i] / _life[i]);

  /// Tail end of particle [i]'s streak (unwrapped, behind the head).
  double tailX(int i) => _x[i] - _dirX * _trailLength;
  double tailY(int i) => _y[i] - _dirY * _trailLength;

  /// True when the streak of particle [i] straddles the wrap seam. Such a
  /// streak would be drawn across the whole field, so renderers must skip it.
  /// Because [margin] exceeds the trail length these are always off-screen.
  bool isTrailBroken(int i) {
    final tx = tailX(i);
    final ty = tailY(i);
    return tx < -margin ||
        tx >= _width + margin ||
        ty < -margin ||
        ty >= _height + margin;
  }

  /// (Re)build the field for a viewport. Called when the size changes; also
  /// seeds immediately so the very first painted frame is fully populated.
  void resize(double width, double height) {
    if (width <= 0 || height <= 0) return;
    if (width == _width && height == _height && _count > 0) return;
    _width = width;
    _height = height;
    _tw = width + 2 * margin;
    _th = height + 2 * margin;

    var cell = cellSize;
    while ((_tw / cell).ceil() * (_th / cell).ceil() > maxParticles) {
      cell *= 1.1;
    }
    _cols = max(1, (_tw / cell).ceil());
    _rows = max(1, (_th / cell).ceil());
    _cw = _tw / _cols;
    _ch = _th / _rows;
    _count = _cols * _rows;

    _fx = Float64List(_count);
    _fy = Float64List(_count);
    _x = Float64List(_count);
    _y = Float64List(_count);
    _age = Float64List(_count);
    _life = Float64List(_count);

    for (var i = 0; i < _count; i++) {
      _jitterInCell(i);
      _life[i] = _randLife();
      _age[i] = _rng.nextDouble() * _life[i]; // staggered 0..maxAge
    }
    _project();
  }

  /// Set the wind motion for subsequent [advance] calls.
  void setMotion(double screenAngleRad, double pxPerSec, double trailLength) {
    _dirX = cos(screenAngleRad);
    _dirY = sin(screenAngleRad);
    _vx = _dirX * pxPerSec;
    _vy = _dirY * pxPerSec;
    _trailLength = min(trailLength, margin - 8);
  }

  /// Advance the simulation by [dt] seconds (clamped to avoid jumps after the
  /// app was paused). Allocation-free.
  void advance(double dt) {
    if (_count == 0) return;
    dt = dt.clamp(0.0, 0.05);
    _offX = (_offX + _vx * dt) % _tw;
    _offY = (_offY + _vy * dt) % _th;
    for (var i = 0; i < _count; i++) {
      var a = _age[i] + dt;
      if (a >= _life[i]) {
        // Respawn inside the particle's own cell, fully faded out.
        a -= _life[i];
        _jitterInCell(i);
        _life[i] = _randLife();
        if (a >= _life[i]) a = 0;
      }
      _age[i] = a;
    }
    _project();
  }

  void clear() {
    _count = 0;
    _width = 0;
    _height = 0;
    _offX = 0;
    _offY = 0;
  }

  // ── private ──────────────────────────────────────────────────────────

  double _randLife() => minLife + _rng.nextDouble() * (maxLife - minLife);

  void _jitterInCell(int i) {
    final col = i % _cols;
    final row = i ~/ _cols;
    _fx[i] = (col + _rng.nextDouble()) * _cw;
    _fy[i] = (row + _rng.nextDouble()) * _ch;
  }

  void _project() {
    for (var i = 0; i < _count; i++) {
      _x[i] = (_fx[i] + _offX) % _tw - margin;
      _y[i] = (_fy[i] + _offY) % _th - margin;
    }
  }
}

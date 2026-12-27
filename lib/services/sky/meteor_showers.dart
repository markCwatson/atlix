/// Annual major meteor shower entry from the International Meteor Organization
/// (IMO) meteor shower calendar.
class MeteorShower {
  final String name;
  final String code;

  /// Typical peak calendar month (1–12) and day (1–31).
  final int peakMonth;
  final int peakDay;

  /// Typical Zenithal Hourly Rate (ZHR) at peak under dark skies.
  final int zhr;

  /// Radiant J2000 Right Ascension (degrees) and Declination (degrees).
  final double radiantRaDeg;
  final double radiantDecDeg;

  /// Parent body (comet or asteroid).
  final String parentBody;

  const MeteorShower({
    required this.name,
    required this.code,
    required this.peakMonth,
    required this.peakDay,
    required this.zhr,
    required this.radiantRaDeg,
    required this.radiantDecDeg,
    required this.parentBody,
  });
}

/// A meteor shower whose peak falls within the query window around a date.
class ActiveMeteorShower {
  final MeteorShower shower;
  final DateTime peakDate;

  /// Signed days from query date to peak (0 = tonight, +2 = in 2 days, -1 = yesterday).
  final int daysFromPeak;

  const ActiveMeteorShower({
    required this.shower,
    required this.peakDate,
    required this.daysFromPeak,
  });
}

/// Static table of major annual meteor showers (IMO calendar).
class MeteorShowerCatalog {
  const MeteorShowerCatalog._();

  static const String sourceAttribution =
      'International Meteor Organization (IMO) Annual Meteor Shower Calendar';

  static const List<MeteorShower> all = [
    MeteorShower(
      name: 'Quadrantids',
      code: 'QUA',
      peakMonth: 1,
      peakDay: 3,
      zhr: 80,
      radiantRaDeg: 230.0,
      radiantDecDeg: 49.0,
      parentBody: '2003 EH1',
    ),
    MeteorShower(
      name: 'Lyrids',
      code: 'LYR',
      peakMonth: 4,
      peakDay: 22,
      zhr: 18,
      radiantRaDeg: 271.0,
      radiantDecDeg: 34.0,
      parentBody: 'C/1861 G1 Thatcher',
    ),
    MeteorShower(
      name: 'Eta Aquariids',
      code: 'ETA',
      peakMonth: 5,
      peakDay: 6,
      zhr: 50,
      radiantRaDeg: 338.0,
      radiantDecDeg: -1.0,
      parentBody: '1P/Halley',
    ),
    MeteorShower(
      name: 'Southern Delta Aquariids',
      code: 'SDA',
      peakMonth: 7,
      peakDay: 30,
      zhr: 25,
      radiantRaDeg: 340.0,
      radiantDecDeg: -16.0,
      parentBody: '96P/Machholz',
    ),
    MeteorShower(
      name: 'Alpha Capricornids',
      code: 'CAP',
      peakMonth: 7,
      peakDay: 30,
      zhr: 5,
      radiantRaDeg: 307.0,
      radiantDecDeg: -10.0,
      parentBody: '169P/NEAT',
    ),
    MeteorShower(
      name: 'Perseids',
      code: 'PER',
      peakMonth: 8,
      peakDay: 12,
      zhr: 100,
      radiantRaDeg: 48.0,
      radiantDecDeg: 58.0,
      parentBody: '109P/Swift-Tuttle',
    ),
    MeteorShower(
      name: 'Draconids',
      code: 'DRA',
      peakMonth: 10,
      peakDay: 8,
      zhr: 10,
      radiantRaDeg: 262.0,
      radiantDecDeg: 54.0,
      parentBody: '21P/Giacobini-Zinner',
    ),
    MeteorShower(
      name: 'Orionids',
      code: 'ORI',
      peakMonth: 10,
      peakDay: 21,
      zhr: 20,
      radiantRaDeg: 95.0,
      radiantDecDeg: 16.0,
      parentBody: '1P/Halley',
    ),
    MeteorShower(
      name: 'Southern Taurids',
      code: 'STA',
      peakMonth: 11,
      peakDay: 5,
      zhr: 5,
      radiantRaDeg: 52.0,
      radiantDecDeg: 15.0,
      parentBody: '2P/Encke',
    ),
    MeteorShower(
      name: 'Northern Taurids',
      code: 'NTA',
      peakMonth: 11,
      peakDay: 12,
      zhr: 5,
      radiantRaDeg: 58.0,
      radiantDecDeg: 22.0,
      parentBody: '2P/Encke',
    ),
    MeteorShower(
      name: 'Leonids',
      code: 'LEO',
      peakMonth: 11,
      peakDay: 17,
      zhr: 15,
      radiantRaDeg: 152.0,
      radiantDecDeg: 22.0,
      parentBody: '55P/Tempel-Tuttle',
    ),
    MeteorShower(
      name: 'Geminids',
      code: 'GEM',
      peakMonth: 12,
      peakDay: 14,
      zhr: 120,
      radiantRaDeg: 112.0,
      radiantDecDeg: 33.0,
      parentBody: '3200 Phaethon',
    ),
    MeteorShower(
      name: 'Ursids',
      code: 'URS',
      peakMonth: 12,
      peakDay: 22,
      zhr: 10,
      radiantRaDeg: 217.0,
      radiantDecDeg: 76.0,
      parentBody: '8P/Tuttle',
    ),
  ];

  /// Returns meteor showers peaking within ±[windowDays] of [date] (handles
  /// year boundaries like Dec 29 ↔ Jan 3 Quadrantids).
  static List<ActiveMeteorShower> activeNear(
    DateTime date, {
    int windowDays = 7,
  }) {
    final target = DateTime.utc(date.year, date.month, date.day);
    final hits = <ActiveMeteorShower>[];
    for (final s in all) {
      for (final y in [target.year - 1, target.year, target.year + 1]) {
        final peak = DateTime.utc(y, s.peakMonth, s.peakDay);
        final diff = peak.difference(target).inDays;
        if (diff.abs() <= windowDays) {
          hits.add(ActiveMeteorShower(
            shower: s,
            peakDate: peak,
            daysFromPeak: diff,
          ));
          break;
        }
      }
    }
    hits.sort((a, b) => a.daysFromPeak.abs().compareTo(b.daysFromPeak.abs()));
    return hits;
  }
}

import Foundation
import FestivalCore

// MARK: - Instrument chart fixtures

extension FirstRunDemoPool {
    /// Builds a distinct three-day Score History fixture for every visible instrument.
    ///
    /// Lead delegates byte-for-byte to the established chart fixture so existing production
    /// chart sizing and scores remain stable.
    ///
    /// - Parameters:
    ///   - instrument: Instrument whose chart is illustrated.
    ///   - now: Presentation date captured once by the mounted guide.
    ///   - calendar: Calendar and time zone that own the day offsets.
    /// - Returns: Chronological entries with instrument-specific score and accuracy values.
    static func chartHistory(
        for instrument: Instrument, now: Date, calendar: Calendar = .current
    ) -> [ScoreHistoryEntry] {
        if instrument == .lead {
            return chartHistory(now: now, calendar: calendar)
        }
        let samples: [(score: Int, accuracy: Double, fullCombo: Bool)] = switch instrument {
        case .lead:
            []
        case .bass:
            [(186_200, 68, false), (309_800, 84, false), (438_700, 100, true)]
        case .drums:
            [(204_900, 65, false), (368_400, 88, false), (472_100, 99, false)]
        case .vocals:
            [(172_600, 72, false), (294_300, 86, false), (421_900, 100, true)]
        case .proLead:
            [(228_400, 61, false), (371_600, 81, false), (495_200, 98, false)]
        case .proBass:
            [(194_800, 70, false), (318_900, 91, false), (459_500, 100, true)]
        case .karaoke:
            [(165_300, 74, false), (285_700, 89, false), (407_600, 97, false)]
        case .proCymbals:
            [(239_100, 66, false), (382_800, 83, false), (503_900, 100, true)]
        case .proDrums:
            [(216_700, 63, false), (361_500, 79, false), (468_300, 96, false)]
        }
        return samples.enumerated().compactMap { index, sample in
            guard let day = calendar.date(
                byAdding: .day, value: index - 2, to: now
            ),
                  let noon = calendar.date(
                      bySettingHour: 12, minute: 0, second: 0, of: day
                  ) else {
                return nil
            }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            formatter.timeZone = calendar.timeZone
            return ScoreHistoryEntry(
                songId: "first-run-demo", instrument: instrument.rawValue,
                newScore: sample.score, newRank: sample.fullCombo ? 1 : 2,
                accuracy: sample.accuracy * 10_000,
                isFullCombo: sample.fullCombo,
                stars: sample.fullCombo ? 6 : 5, season: 12,
                changedAt: formatter.string(from: noon)
            )
        }
    }
}

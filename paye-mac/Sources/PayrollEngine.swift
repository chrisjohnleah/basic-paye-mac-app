import Foundation

// MARK: - 2026-27 UK Tax Year & RTI Constants

public enum TaxYear2026 {
    public static let label = "2026–27"
    public static let asciiLabel = "2026-27"
    public static let startDate = "2026-04-06"
    public static let endDate = "2027-04-05"
    public static let rtiCode = "26-27"

    public static let govTalkNamespace = "http://www.govtalk.gov.uk/CM/envelope"
    public static let fpsNamespace = "http://www.govtalk.gov.uk/taxation/PAYE/RTI/FullPaymentSubmission/26-27/1"
    public static let fpsSchemaVersion = "2027-v1.0"
    public static let previewVendorID = "0000"
    public static let previewVendorNote = "TEST-PENDING-VENDOR-ID"
    public static let previewProductName = "Basic PAYE Native (Preview)"
    public static let previewProductVersion = "1.0.0-preview"

    public static let studentLoanRatePct: Int64 = 9
    public static let postgradLoanRatePct: Int64 = 6
    public static let postgradAnnualThresholdPence: Int64 = 2_100_000
}

// MARK: - Core Domain Types

public enum CalcError: Error, Equatable, Sendable, LocalizedError {
    case invalidTaxCode(String)
    case invalidPeriod(Int64, max: Int64)

    public var errorDescription: String? {
        switch self {
        case .invalidTaxCode(let raw):
            return "Invalid UK tax code \"\(raw)\". Try 1257L, S1257L, C1257L, BR, D0, 0T, NT, or K500."
        case .invalidPeriod(let period, let max):
            return "Pay period \(period) is out of range (must be 1 to \(max))."
        }
    }
}

public enum TaxRegion: String, Equatable, Hashable, Sendable, CaseIterable {
    case rUK = "rUK"
    case scotland = "Scotland"
    case wales = "Wales"

    public var badgeLabel: String {
        switch self {
        case .rUK: return "England & NI"
        case .scotland: return "Scotland (SRIT)"
        case .wales: return "Wales (WRIT)"
        }
    }
}

public enum PayFrequency: String, Equatable, Hashable, Sendable, CaseIterable, Identifiable, Codable {
    case monthly = "Monthly"
    case weekly = "Weekly"

    public var id: String { rawValue }

    public var periodsPerYear: Int64 {
        switch self {
        case .weekly: return 52
        case .monthly: return 12
        }
    }

    public var rtiCode: String {
        switch self {
        case .weekly: return "W1"
        case .monthly: return "M1"
        }
    }

    public var periodUnitName: String {
        switch self {
        case .weekly: return "Week"
        case .monthly: return "Month"
        }
    }

    public var label: String { rawValue }
}

public enum NiCategory: String, Equatable, Hashable, Sendable, CaseIterable, Identifiable, Codable {
    case A, B, C, H, J, M, V, X

    public var id: String { rawValue }

    public var letter: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .A: return "A — Standard employee"
        case .B: return "B — Married women's reduced rate"
        case .C: return "C — Over State Pension age"
        case .H: return "H — Apprentice under 25"
        case .J: return "J — Deferred employee NI"
        case .M: return "M — Employee under 21"
        case .V: return "V — Armed forces veteran"
        case .X: return "X — Exempt from NI"
        }
    }

    public static func parse(_ raw: String) -> NiCategory? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard trimmed.count == 1 else { return nil }
        return NiCategory(rawValue: trimmed)
    }
}

public enum StudentLoanPlan: String, Equatable, Hashable, Sendable, CaseIterable, Identifiable, Codable {
    case none = "None"
    case plan1 = "Plan 1"
    case plan2 = "Plan 2"
    case plan4 = "Plan 4"
    case plan5 = "Plan 5"

    public var id: String { rawValue }

    public var label: String { rawValue }

    public var rtiCode: String? {
        switch self {
        case .none: return nil
        case .plan1: return "01"
        case .plan2: return "02"
        case .plan4: return "04"
        case .plan5: return "05"
        }
    }

    public var annualThresholdPence: Int64 {
        switch self {
        case .none: return 0
        case .plan1: return 2_690_000
        case .plan2: return 2_938_500
        case .plan4: return 3_379_500
        case .plan5: return 2_500_000
        }
    }

    public func thresholdPence(for freq: PayFrequency) -> Int64 {
        switch (self, freq) {
        case (.none, _): return 0
        case (.plan1, .monthly): return 224_166
        case (.plan1, .weekly): return 51_730
        case (.plan2, .monthly): return 244_875
        case (.plan2, .weekly): return 56_509
        case (.plan4, .monthly): return 281_625
        case (.plan4, .weekly): return 64_990
        case (.plan5, .monthly): return 208_333
        case (.plan5, .weekly): return 48_076
        }
    }

    public static func parse(_ raw: String) -> StudentLoanPlan {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch t {
        case "1", "01", "Plan 1", "Plan1": return .plan1
        case "2", "02", "Plan 2", "Plan2": return .plan2
        case "4", "04", "Plan 4", "Plan4": return .plan4
        case "5", "05", "Plan 5", "Plan5": return .plan5
        default: return .none
        }
    }
}

public enum PensionScheme: String, Equatable, Hashable, Sendable, CaseIterable, Identifiable, Codable {
    case none = "None"
    case reliefAtSource = "Relief at Source"
    case netPay = "Net Pay"

    public var id: String { rawValue }
}

public enum PensionBasis: String, Equatable, Hashable, Sendable, CaseIterable, Identifiable, Codable {
    case qualifyingEarnings = "Qualifying Earnings"
    case totalPay = "Total Pay"

    public var id: String { rawValue }
}

public enum DirectorNiMethod: String, Equatable, Hashable, Sendable, CaseIterable, Identifiable {
    case nonDirector = "Standard"
    case annual = "Director Annual (AN)"

    public var id: String { rawValue }
}

// MARK: - Rate & Threshold Tables (2026-27)

public struct TaxBand: Equatable, Sendable {
    public let lowerPence: Int64
    /// `-1` denotes an unbounded top band.
    public let upperPence: Int64
    public let ratePct: Int64
}

public struct NiThresholds: Equatable, Sendable {
    public let lelPence: Int64
    public let ptPence: Int64
    public let stPence: Int64
    public let uelPence: Int64
    public let ustPence: Int64
}

public struct NiRates: Equatable, Sendable {
    public let eeMainBps: Int64
    public let eeAboveUelBps: Int64
    public let erMainBps: Int64
    public let erAboveUstBps: Int64
}

public struct PensionBand: Equatable, Sendable {
    public let lowerPence: Int64
    public let upperPence: Int64
}

public enum Rates2026 {
    public static func taxBands(for region: TaxRegion) -> [TaxBand] {
        switch region {
        case .scotland:
            return [
                TaxBand(lowerPence: 0, upperPence: 282_700, ratePct: 19),
                TaxBand(lowerPence: 282_700, upperPence: 1_492_100, ratePct: 20),
                TaxBand(lowerPence: 1_492_100, upperPence: 3_109_200, ratePct: 21),
                TaxBand(lowerPence: 3_109_200, upperPence: 6_243_000, ratePct: 42),
                TaxBand(lowerPence: 6_243_000, upperPence: 12_514_000, ratePct: 45),
                TaxBand(lowerPence: 12_514_000, upperPence: -1, ratePct: 48),
            ]
        case .rUK, .wales:
            return [
                TaxBand(lowerPence: 0, upperPence: 3_770_000, ratePct: 20),
                TaxBand(lowerPence: 3_770_000, upperPence: 12_514_000, ratePct: 40),
                TaxBand(lowerPence: 12_514_000, upperPence: -1, ratePct: 45),
            ]
        }
    }

    public static func niThresholds(for freq: PayFrequency) -> NiThresholds {
        switch freq {
        case .weekly:
            return NiThresholds(
                lelPence: 12_900,
                ptPence: 24_200,
                stPence: 9_600,
                uelPence: 96_700,
                ustPence: 96_700
            )
        case .monthly:
            return NiThresholds(
                lelPence: 55_900,
                ptPence: 104_800,
                stPence: 41_700,
                uelPence: 418_900,
                ustPence: 418_900
            )
        }
    }

    public static let niThresholdsAnnual = NiThresholds(
        lelPence: 670_800,
        ptPence: 1_257_000,
        stPence: 500_000,
        uelPence: 5_027_000,
        ustPence: 5_027_000
    )

    public static func niRates(for cat: NiCategory) -> NiRates {
        switch cat {
        case .A:
            return NiRates(eeMainBps: 800, eeAboveUelBps: 200, erMainBps: 1500, erAboveUstBps: 1500)
        case .M, .H, .V:
            return NiRates(eeMainBps: 800, eeAboveUelBps: 200, erMainBps: 0, erAboveUstBps: 1500)
        case .C:
            return NiRates(eeMainBps: 0, eeAboveUelBps: 0, erMainBps: 1500, erAboveUstBps: 1500)
        case .B:
            return NiRates(eeMainBps: 185, eeAboveUelBps: 200, erMainBps: 1500, erAboveUstBps: 1500)
        case .J:
            return NiRates(eeMainBps: 200, eeAboveUelBps: 200, erMainBps: 1500, erAboveUstBps: 1500)
        case .X:
            return NiRates(eeMainBps: 0, eeAboveUelBps: 0, erMainBps: 0, erAboveUstBps: 0)
        }
    }

    public static func postgradLoanThreshold(for freq: PayFrequency) -> Int64 {
        switch freq {
        case .monthly: return 175_000
        case .weekly: return 40_384
        }
    }

    public static func pensionQualifyingBand(for freq: PayFrequency) -> PensionBand {
        switch freq {
        case .monthly:
            return PensionBand(lowerPence: 52_000, upperPence: 418_900)
        case .weekly:
            return PensionBand(lowerPence: 12_000, upperPence: 96_700)
        }
    }
}

// MARK: - Calculation Structures

public enum TaxCodeKind: Equatable, Sendable {
    case standardAllowance(Int64)
    case kCode(Int64)
    case zeroAllowance
    case flatRate(Int64)
    case noTax
}

public struct TaxCode: Equatable, Sendable {
    public let region: TaxRegion
    public let kind: TaxCodeKind
    public let w1m1: Bool
}

public struct PayeResult: Equatable, Sendable {
    public let taxablePayPence: Int64
    public let taxDuePence: Int64
    public let cumulativeTaxPence: Int64
    public let cappedByRegulatoryLimit: Bool
}

public struct NiResult: Equatable, Sendable {
    public let employeeNiPence: Int64
    public let employerNiPence: Int64
    public let atLelPence: Int64
    public let lelToPtPence: Int64
    public let ptToUelPence: Int64
}

public struct PensionResult: Equatable, Sendable {
    public let qualifyingEarningsPence: Int64
    public let employeeGrossPence: Int64
    public let employeeCashPence: Int64
    public let basicRateReliefPence: Int64
    public let employerPence: Int64
}

public struct PayslipInput: Equatable, Sendable {
    public var grossPayPence: Int64
    public var frequency: PayFrequency
    public var periodNumber: Int64
    public var taxCode: String
    public var w1m1: Bool
    public var ytdTaxablePayPence: Int64
    public var ytdTaxPaidPence: Int64
    public var niCategory: NiCategory
    public var directorMethod: DirectorNiMethod
    public var ytdNiPayPence: Int64
    public var ytdEeNiPence: Int64
    public var ytdErNiPence: Int64
    public var studentLoan: StudentLoanPlan
    public var postgradLoan: Bool
    public var pensionScheme: PensionScheme
    public var pensionBasis: PensionBasis
    /// Employee gross pension percentage in basis points (500 = 5.00%).
    public var pensionEeBps: Int64
    /// Employer pension percentage in basis points (300 = 3.00%).
    public var pensionErBps: Int64

    public init(
        grossPayPence: Int64 = 350_000,
        frequency: PayFrequency = .monthly,
        periodNumber: Int64 = 1,
        taxCode: String = "1257L",
        w1m1: Bool = false,
        ytdTaxablePayPence: Int64 = 0,
        ytdTaxPaidPence: Int64 = 0,
        niCategory: NiCategory = .A,
        directorMethod: DirectorNiMethod = .nonDirector,
        ytdNiPayPence: Int64 = 0,
        ytdEeNiPence: Int64 = 0,
        ytdErNiPence: Int64 = 0,
        studentLoan: StudentLoanPlan = .plan2,
        postgradLoan: Bool = false,
        pensionScheme: PensionScheme = .reliefAtSource,
        pensionBasis: PensionBasis = .qualifyingEarnings,
        pensionEeBps: Int64 = 500,
        pensionErBps: Int64 = 300
    ) {
        self.grossPayPence = grossPayPence
        self.frequency = frequency
        self.periodNumber = periodNumber
        self.taxCode = taxCode
        self.w1m1 = w1m1
        self.ytdTaxablePayPence = ytdTaxablePayPence
        self.ytdTaxPaidPence = ytdTaxPaidPence
        self.niCategory = niCategory
        self.directorMethod = directorMethod
        self.ytdNiPayPence = ytdNiPayPence
        self.ytdEeNiPence = ytdEeNiPence
        self.ytdErNiPence = ytdErNiPence
        self.studentLoan = studentLoan
        self.postgradLoan = postgradLoan
        self.pensionScheme = pensionScheme
        self.pensionBasis = pensionBasis
        self.pensionEeBps = pensionEeBps
        self.pensionErBps = pensionErBps
    }
}

public struct PayslipResult: Equatable, Sendable {
    public let parsedTaxCode: TaxCode
    public let grossPayPence: Int64
    public let taxablePayPence: Int64
    public let payeTaxPence: Int64
    public let taxCapped: Bool
    public let employeeNiPence: Int64
    public let employerNiPence: Int64
    public let niAtLelPence: Int64
    public let niLelToPtPence: Int64
    public let niPtToUelPence: Int64
    public let studentLoanPence: Int64
    public let postgradLoanPence: Int64
    public let pensionQualifyingPence: Int64
    public let pensionEeGrossPence: Int64
    public let pensionEeCashPence: Int64
    public let pensionReliefPence: Int64
    public let pensionErPence: Int64
    public let totalDeductionsPence: Int64
    public let netPayPence: Int64
    public let totalEmployerCostPence: Int64
}

// MARK: - Payroll Calculation Engine (Exact Integer Pence)

public enum PayrollEngine {
    private static func parseNonNegDigits(_ s: Substring) -> Int64? {
        guard !s.isEmpty else { return nil }
        var acc: Int64 = 0
        for scalar in s.unicodeScalars {
            guard scalar.value >= 48 && scalar.value <= 57 else { return nil }
            acc = acc * 10 + Int64(scalar.value - 48)
            if acc > 999_999 { return nil }
        }
        return acc
    }

    private enum FastTaxCodeParse {
        case parsed(TaxCode)
        case invalid
        case needsUnicodePath
    }

    /// Zero-allocation ASCII tax-code parser working directly on UTF-8 bytes (mirrors the Unicode path exactly).
    /// Anything outside plain ASCII (or containing CR, which forms a grapheme with LF) defers to the Unicode path.
    private static func parseTaxCodeASCII(_ buf: UnsafeBufferPointer<UInt8>, w1m1: Bool) -> FastTaxCodeParse {
        @inline(__always) func isWS(_ b: UInt8) -> Bool { b == 32 || (b >= 9 && b <= 13) }
        @inline(__always) func up(_ b: UInt8) -> UInt8 { (b >= 97 && b <= 122) ? b &- 32 : b }

        for b in buf where b >= 0x80 || b == 13 { return .needsUnicodePath }

        var lo = 0
        var hi = buf.count
        while lo < hi && isWS(buf[lo]) { lo += 1 }
        while hi > lo && isWS(buf[hi - 1]) { hi -= 1 }
        if lo == hi { return .invalid }

        @inline(__always) func ch(_ i: Int) -> UInt8 { up(buf[i]) }
        @inline(__always) func trimWS() {
            while lo < hi && isWS(buf[lo]) { lo += 1 }
            while hi > lo && isWS(buf[hi - 1]) { hi -= 1 }
        }

        var basisW1M1 = w1m1
        let n = hi - lo
        if n >= 3, ch(hi - 3) == 32, ch(hi - 2) == 87 || ch(hi - 2) == 77, ch(hi - 1) == 49 {
            basisW1M1 = true
            hi -= 3
            trimWS()
        } else if n >= 2, ch(hi - 2) == 87 || ch(hi - 2) == 77, ch(hi - 1) == 49 {
            basisW1M1 = true
            hi -= 2
            trimWS()
        } else if n >= 2, ch(hi - 2) == 32, ch(hi - 1) == 88 {
            basisW1M1 = true
            hi -= 2
            trimWS()
        } else if n > 2, ch(hi - 1) == 88 {
            basisW1M1 = true
            hi -= 1
            trimWS()
        }

        if lo == hi { return .invalid }

        // "NT"
        if hi - lo == 2, ch(lo) == 78, ch(lo + 1) == 84 {
            return .parsed(TaxCode(region: .rUK, kind: .noTax, w1m1: basisW1M1))
        }

        var region = TaxRegion.rUK
        var cLo = lo
        if ch(lo) == 83 {
            region = .scotland
            cLo += 1
        } else if ch(lo) == 67 {
            region = .wales
            cLo += 1
        }
        if cLo == hi { return .invalid }
        let len = hi - cLo

        if len == 2 {
            let a = ch(cLo)
            let b = ch(cLo + 1)
            if a == 66, b == 82 { // BR
                return .parsed(TaxCode(region: region, kind: .flatRate(20), w1m1: basisW1M1))
            }
            if a == 48, b == 84 { // 0T
                return .parsed(TaxCode(region: region, kind: .zeroAllowance, w1m1: basisW1M1))
            }
            if a == 68 { // D0..D3
                switch b {
                case 48:
                    return .parsed(TaxCode(region: region, kind: .flatRate(region == .scotland ? 21 : 40), w1m1: basisW1M1))
                case 49:
                    return .parsed(TaxCode(region: region, kind: .flatRate(region == .scotland ? 42 : 45), w1m1: basisW1M1))
                case 50:
                    guard region == .scotland else { return .invalid }
                    return .parsed(TaxCode(region: region, kind: .flatRate(45), w1m1: basisW1M1))
                case 51:
                    guard region == .scotland else { return .invalid }
                    return .parsed(TaxCode(region: region, kind: .flatRate(48), w1m1: basisW1M1))
                default:
                    break
                }
            }
        }

        @inline(__always) func digits(_ from: Int, _ to: Int) -> Int64? {
            guard from < to else { return nil }
            var acc: Int64 = 0
            var i = from
            while i < to {
                let b = buf[i]
                guard b >= 48 && b <= 57 else { return nil }
                acc = acc * 10 + Int64(b - 48)
                if acc > 999_999 { return nil }
                i += 1
            }
            return acc
        }

        let first = ch(cLo)
        if first == 75 { // K
            guard let num = digits(cLo + 1, hi) else { return .invalid }
            return .parsed(TaxCode(region: region, kind: .kCode(num), w1m1: basisW1M1))
        }

        let last = ch(hi - 1)
        if last == 76 || last == 77 || last == 78 || last == 84 { // L M N T
            guard let num = digits(cLo, hi - 1) else { return .invalid }
            if num == 0 && last == 84 {
                return .parsed(TaxCode(region: region, kind: .zeroAllowance, w1m1: basisW1M1))
            }
            return .parsed(TaxCode(region: region, kind: .standardAllowance(num), w1m1: basisW1M1))
        }

        return .invalid
    }

    public static func parseTaxCode(_ raw: String, w1m1: Bool) throws -> TaxCode {
        var scratch = raw
        let fast = scratch.withUTF8 { parseTaxCodeASCII($0, w1m1: w1m1) }
        switch fast {
        case .parsed(let code): return code
        case .invalid: throw CalcError.invalidTaxCode(raw)
        case .needsUnicodePath: return try parseTaxCodeUnicode(raw, w1m1: w1m1)
        }
    }

    private static func parseTaxCodeUnicode(_ raw: String, w1m1: Bool) throws -> TaxCode {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmed.isEmpty else { throw CalcError.invalidTaxCode(raw) }

        var basisW1M1 = w1m1
        var body = trimmed[...]

        if body.hasSuffix(" W1") || body.hasSuffix(" M1") {
            basisW1M1 = true
            body = body.dropLast(3).trimmingWhitespace()
        } else if body.hasSuffix("W1") || body.hasSuffix("M1") {
            basisW1M1 = true
            body = body.dropLast(2).trimmingWhitespace()
        } else if body.hasSuffix(" X") {
            basisW1M1 = true
            body = body.dropLast(2).trimmingWhitespace()
        } else if body.count > 2 && body.hasSuffix("X") {
            basisW1M1 = true
            body = body.dropLast(1).trimmingWhitespace()
        }

        guard !body.isEmpty else { throw CalcError.invalidTaxCode(raw) }

        if body == "NT" {
            return TaxCode(region: .rUK, kind: .noTax, w1m1: basisW1M1)
        }

        let region: TaxRegion
        let core: Substring
        if body.first == "S" {
            region = .scotland
            core = body.dropFirst()
        } else if body.first == "C" {
            region = .wales
            core = body.dropFirst()
        } else {
            region = .rUK
            core = body
        }

        guard !core.isEmpty else { throw CalcError.invalidTaxCode(raw) }

        if core == "BR" {
            return TaxCode(region: region, kind: .flatRate(20), w1m1: basisW1M1)
        }
        if core == "0T" {
            return TaxCode(region: region, kind: .zeroAllowance, w1m1: basisW1M1)
        }
        if core == "D0" {
            let rate: Int64 = (region == .scotland) ? 21 : 40
            return TaxCode(region: region, kind: .flatRate(rate), w1m1: basisW1M1)
        }
        if core == "D1" {
            let rate: Int64 = (region == .scotland) ? 42 : 45
            return TaxCode(region: region, kind: .flatRate(rate), w1m1: basisW1M1)
        }
        if core == "D2" {
            guard region == .scotland else { throw CalcError.invalidTaxCode(raw) }
            return TaxCode(region: region, kind: .flatRate(45), w1m1: basisW1M1)
        }
        if core == "D3" {
            guard region == .scotland else { throw CalcError.invalidTaxCode(raw) }
            return TaxCode(region: region, kind: .flatRate(48), w1m1: basisW1M1)
        }

        if core.first == "K" {
            guard let num = parseNonNegDigits(core.dropFirst()) else {
                throw CalcError.invalidTaxCode(raw)
            }
            return TaxCode(region: region, kind: .kCode(num), w1m1: basisW1M1)
        }

        if let last = core.last, last == "L" || last == "M" || last == "N" || last == "T" {
            guard let num = parseNonNegDigits(core.dropLast()) else {
                throw CalcError.invalidTaxCode(raw)
            }
            if num == 0 && last == "T" {
                return TaxCode(region: region, kind: .zeroAllowance, w1m1: basisW1M1)
            }
            return TaxCode(region: region, kind: .standardAllowance(num), w1m1: basisW1M1)
        }

        throw CalcError.invalidTaxCode(raw)
    }

    private static func progressiveTaxPence(
        region: TaxRegion,
        taxableXN: Int64,
        period: Int64,
        periodsPerYear: Int64
    ) -> Int64 {
        guard taxableXN > 0 else { return 0 }
        var acc: Int64 = 0
        // Inline, allocation-free banding (constants mirror `Rates2026.taxBands(for:)`). Short-circuit == `break`.
        switch region {
        case .scotland:
            _ = band(0, 282_700, 19, taxableXN, period, &acc)
                && band(282_700, 1_492_100, 20, taxableXN, period, &acc)
                && band(1_492_100, 3_109_200, 21, taxableXN, period, &acc)
                && band(3_109_200, 6_243_000, 42, taxableXN, period, &acc)
                && band(6_243_000, 12_514_000, 45, taxableXN, period, &acc)
                && band(12_514_000, -1, 48, taxableXN, period, &acc)
        case .rUK, .wales:
            _ = band(0, 3_770_000, 20, taxableXN, period, &acc)
                && band(3_770_000, 12_514_000, 40, taxableXN, period, &acc)
                && band(12_514_000, -1, 45, taxableXN, period, &acc)
        }
        return acc / (100 * periodsPerYear)
    }

    @inline(__always)
    private static func band(_ lower: Int64, _ upper: Int64, _ ratePct: Int64, _ taxableXN: Int64, _ period: Int64, _ acc: inout Int64) -> Bool {
        let loScaled = lower * period
        if taxableXN <= loScaled { return false }
        let slice: Int64 = upper < 0 ? taxableXN - loScaled : min(taxableXN, upper * period) - loScaled
        if slice > 0 { acc += slice * ratePct }
        return true
    }

    public static func calculatePaye(
        code: TaxCode,
        frequency: PayFrequency,
        periodNumber: Int64,
        periodTaxablePayPence: Int64,
        ytdTaxablePayPence: Int64,
        ytdTaxPaidPence: Int64
    ) throws -> PayeResult {
        let n = frequency.periodsPerYear
        guard periodNumber >= 1 && periodNumber <= n else {
            throw CalcError.invalidPeriod(periodNumber, max: n)
        }

        if case .noTax = code.kind {
            let cumPay = code.w1m1 ? periodTaxablePayPence : (ytdTaxablePayPence + periodTaxablePayPence)
            return PayeResult(
                taxablePayPence: cumPay,
                taxDuePence: 0,
                cumulativeTaxPence: code.w1m1 ? 0 : ytdTaxPaidPence,
                cappedByRegulatoryLimit: false
            )
        }

        let effPeriod: Int64 = code.w1m1 ? 1 : periodNumber
        let effYtdPay: Int64 = code.w1m1 ? 0 : ytdTaxablePayPence
        let effYtdTax: Int64 = code.w1m1 ? 0 : ytdTaxPaidPence
        let cumPay = effYtdPay + periodTaxablePayPence

        let rawCumTax: Int64
        switch code.kind {
        case .noTax:
            rawCumTax = 0
        case .flatRate(let ratePct):
            rawCumTax = cumPay <= 0 ? 0 : (cumPay * ratePct) / 100
        case .zeroAllowance:
            rawCumTax = progressiveTaxPence(
                region: code.region,
                taxableXN: cumPay * n,
                period: effPeriod,
                periodsPerYear: n
            )
        case .standardAllowance(let num):
            let annualAllowance = num * 1_000
            let taxableXN = cumPay * n - annualAllowance * effPeriod
            rawCumTax = progressiveTaxPence(
                region: code.region,
                taxableXN: taxableXN,
                period: effPeriod,
                periodsPerYear: n
            )
        case .kCode(let num):
            let annualAddition = num * 1_000
            let taxableXN = cumPay * n + annualAddition * effPeriod
            rawCumTax = progressiveTaxPence(
                region: code.region,
                taxableXN: taxableXN,
                period: effPeriod,
                periodsPerYear: n
            )
        }

        var periodTax = rawCumTax - effYtdTax
        if code.w1m1 && periodTax < 0 {
            periodTax = 0
        }

        var capped = false
        if periodTax > 0 {
            let maxDeduction = periodTaxablePayPence > 0 ? periodTaxablePayPence / 2 : 0
            if periodTax > maxDeduction {
                periodTax = maxDeduction
                capped = true
            }
        }

        return PayeResult(
            taxablePayPence: cumPay,
            taxDuePence: periodTax,
            cumulativeTaxPence: effYtdTax + periodTax,
            cappedByRegulatoryLimit: capped
        )
    }

    /// SSCR reg 12 exact-percentage NI rounding: round to nearest penny, disregarding a half-penny or less.
    public static func roundNiReg12(_ numBps: Int64) -> Int64 {
        guard numBps > 0 else { return 0 }
        return (numBps + 4_999) / 10_000
    }

    private static func bandWidth(_ pay: Int64, lo: Int64, hi: Int64) -> Int64 {
        guard pay > lo else { return 0 }
        let top = min(pay, hi)
        return max(0, top - lo)
    }

    private static func aboveThreshold(_ pay: Int64, _ threshold: Int64) -> Int64 {
        pay > threshold ? (pay - threshold) : 0
    }

    private static func calculateNi(
        category: NiCategory,
        thresholds: NiThresholds,
        payPence: Int64
    ) -> NiResult {
        guard payPence > 0 else {
            return NiResult(
                employeeNiPence: 0,
                employerNiPence: 0,
                atLelPence: 0,
                lelToPtPence: 0,
                ptToUelPence: 0
            )
        }

        let rates = Rates2026.niRates(for: category)

        let eeBand1 = bandWidth(payPence, lo: thresholds.ptPence, hi: thresholds.uelPence)
        let eeBand2 = aboveThreshold(payPence, thresholds.uelPence)
        let eeNi = roundNiReg12(eeBand1 * rates.eeMainBps + eeBand2 * rates.eeAboveUelBps)

        let erBand1 = bandWidth(payPence, lo: thresholds.stPence, hi: thresholds.ustPence)
        let erBand2 = aboveThreshold(payPence, thresholds.ustPence)
        let erNi = roundNiReg12(erBand1 * rates.erMainBps + erBand2 * rates.erAboveUstBps)

        let atLel = payPence >= thresholds.lelPence ? thresholds.lelPence : 0
        let lelToPt = payPence >= thresholds.lelPence ? bandWidth(payPence, lo: thresholds.lelPence, hi: thresholds.ptPence) : 0
        let ptToUel = payPence >= thresholds.lelPence ? bandWidth(payPence, lo: thresholds.ptPence, hi: thresholds.uelPence) : 0

        return NiResult(
            employeeNiPence: eeNi,
            employerNiPence: erNi,
            atLelPence: atLel,
            lelToPtPence: lelToPt,
            ptToUelPence: ptToUel
        )
    }

    public static func calculateNi(
        category: NiCategory,
        frequency: PayFrequency,
        nicablePayPence: Int64
    ) -> NiResult {
        calculateNi(
            category: category,
            thresholds: Rates2026.niThresholds(for: frequency),
            payPence: nicablePayPence
        )
    }

    public static func calculateDirectorAnnualNi(
        category: NiCategory,
        nicablePayPence: Int64,
        ytdNiPayPence: Int64,
        ytdEeNiPence: Int64,
        ytdErNiPence: Int64
    ) -> NiResult {
        let cumPay = ytdNiPayPence + nicablePayPence
        let cum = calculateNi(category: category, thresholds: Rates2026.niThresholdsAnnual, payPence: cumPay)
        return NiResult(
            employeeNiPence: cum.employeeNiPence - ytdEeNiPence,
            employerNiPence: cum.employerNiPence - ytdErNiPence,
            atLelPence: cum.atLelPence,
            lelToPtPence: cum.lelToPtPence,
            ptToUelPence: cum.ptToUelPence
        )
    }

    public static func calculateStudentLoan(
        plan: StudentLoanPlan,
        frequency: PayFrequency,
        nicablePayPence: Int64
    ) -> Int64 {
        guard plan != .none else { return 0 }
        let threshold = plan.thresholdPence(for: frequency)
        guard nicablePayPence > threshold else { return 0 }
        let excess = nicablePayPence - threshold
        let wholePounds = (excess * TaxYear2026.studentLoanRatePct) / 10_000
        return wholePounds * 100
    }

    public static func calculatePostgradLoan(
        active: Bool,
        frequency: PayFrequency,
        nicablePayPence: Int64
    ) -> Int64 {
        guard active else { return 0 }
        let threshold = Rates2026.postgradLoanThreshold(for: frequency)
        guard nicablePayPence > threshold else { return 0 }
        let excess = nicablePayPence - threshold
        let wholePounds = (excess * TaxYear2026.postgradLoanRatePct) / 10_000
        return wholePounds * 100
    }

    private static func roundHalfUpDiv(_ num: Int64, _ den: Int64) -> Int64 {
        guard num > 0 else { return 0 }
        return (num + den / 2) / den
    }

    public static func calculatePension(
        scheme: PensionScheme,
        basis: PensionBasis,
        frequency: PayFrequency,
        grossPayPence: Int64,
        eeBps: Int64,
        erBps: Int64
    ) -> PensionResult {
        guard scheme != .none && grossPayPence > 0 else {
            return PensionResult(
                qualifyingEarningsPence: 0,
                employeeGrossPence: 0,
                employeeCashPence: 0,
                basicRateReliefPence: 0,
                employerPence: 0
            )
        }

        let qualifying: Int64
        switch basis {
        case .totalPay:
            qualifying = grossPayPence
        case .qualifyingEarnings:
            let band = Rates2026.pensionQualifyingBand(for: frequency)
            qualifying = bandWidth(grossPayPence, lo: band.lowerPence, hi: band.upperPence)
        }

        let eeGross = roundHalfUpDiv(qualifying * eeBps, 10_000)
        let erPence = roundHalfUpDiv(qualifying * erBps, 10_000)

        switch scheme {
        case .none:
            return PensionResult(
                qualifyingEarningsPence: 0,
                employeeGrossPence: 0,
                employeeCashPence: 0,
                basicRateReliefPence: 0,
                employerPence: 0
            )
        case .reliefAtSource:
            let eeCash = roundHalfUpDiv(eeGross * 80, 100)
            let relief = eeGross - eeCash
            return PensionResult(
                qualifyingEarningsPence: qualifying,
                employeeGrossPence: eeGross,
                employeeCashPence: eeCash,
                basicRateReliefPence: relief,
                employerPence: erPence
            )
        case .netPay:
            return PensionResult(
                qualifyingEarningsPence: qualifying,
                employeeGrossPence: eeGross,
                employeeCashPence: eeGross,
                basicRateReliefPence: 0,
                employerPence: erPence
            )
        }
    }

    public static func calculatePayslip(_ input: PayslipInput) throws -> PayslipResult {
        let code = try parseTaxCode(input.taxCode, w1m1: input.w1m1)
        return try calculatePayslip(input, parsedCode: code)
    }

    /// Fast path: tax code already parsed (batch payroll runs parse each employee's code once, then reuse it every period).
    public static func calculatePayslip(_ input: PayslipInput, parsedCode code: TaxCode) throws -> PayslipResult {
        let pension = calculatePension(
            scheme: input.pensionScheme,
            basis: input.pensionBasis,
            frequency: input.frequency,
            grossPayPence: input.grossPayPence,
            eeBps: input.pensionEeBps,
            erBps: input.pensionErBps
        )

        let periodTaxable: Int64
        switch input.pensionScheme {
        case .netPay:
            periodTaxable = max(0, input.grossPayPence - pension.employeeGrossPence)
        case .none, .reliefAtSource:
            periodTaxable = input.grossPayPence
        }

        let paye = try calculatePaye(
            code: code,
            frequency: input.frequency,
            periodNumber: input.periodNumber,
            periodTaxablePayPence: periodTaxable,
            ytdTaxablePayPence: input.ytdTaxablePayPence,
            ytdTaxPaidPence: input.ytdTaxPaidPence
        )

        let ni: NiResult
        switch input.directorMethod {
        case .nonDirector:
            ni = calculateNi(
                category: input.niCategory,
                frequency: input.frequency,
                nicablePayPence: input.grossPayPence
            )
        case .annual:
            ni = calculateDirectorAnnualNi(
                category: input.niCategory,
                nicablePayPence: input.grossPayPence,
                ytdNiPayPence: input.ytdNiPayPence,
                ytdEeNiPence: input.ytdEeNiPence,
                ytdErNiPence: input.ytdErNiPence
            )
        }

        let sl = calculateStudentLoan(
            plan: input.studentLoan,
            frequency: input.frequency,
            nicablePayPence: input.grossPayPence
        )
        let pgl = calculatePostgradLoan(
            active: input.postgradLoan,
            frequency: input.frequency,
            nicablePayPence: input.grossPayPence
        )

        let totalDeductions = paye.taxDuePence + ni.employeeNiPence + sl + pgl + pension.employeeCashPence
        let netPay = input.grossPayPence - totalDeductions
        let totalEmployerCost = input.grossPayPence + ni.employerNiPence + pension.employerPence

        return PayslipResult(
            parsedTaxCode: code,
            grossPayPence: input.grossPayPence,
            taxablePayPence: periodTaxable,
            payeTaxPence: paye.taxDuePence,
            taxCapped: paye.cappedByRegulatoryLimit,
            employeeNiPence: ni.employeeNiPence,
            employerNiPence: ni.employerNiPence,
            niAtLelPence: ni.atLelPence,
            niLelToPtPence: ni.lelToPtPence,
            niPtToUelPence: ni.ptToUelPence,
            studentLoanPence: sl,
            postgradLoanPence: pgl,
            pensionQualifyingPence: pension.qualifyingEarningsPence,
            pensionEeGrossPence: pension.employeeGrossPence,
            pensionEeCashPence: pension.employeeCashPence,
            pensionReliefPence: pension.basicRateReliefPence,
            pensionErPence: pension.employerPence,
            totalDeductionsPence: totalDeductions,
            netPayPence: netPay,
            totalEmployerCostPence: totalEmployerCost
        )
    }
}

// MARK: - Exact Integer Money Formatting & Parsing (Zero Floating Point)

public enum MoneyFormat {
    /// Format exact integer pence as British Sterling (`350_000 -> "£3,500.00"`).
    public static func gbp(_ pence: Int64) -> String {
        let neg = pence < 0
        let absVal: UInt64 = pence.magnitude
        let pounds = absVal / 100
        let rem = UInt8(truncatingIfNeeded: absVal % 100)

        var nd = 1
        var t = pounds
        while t >= 10 { t /= 10; nd += 1 }
        let total = (neg ? 1 : 0) + 2 + nd + (nd - 1) / 3 + 3

        return String(unsafeUninitializedCapacity: total) { buf in
            var i = total - 1
            buf[i] = 48 &+ rem % 10; i -= 1
            buf[i] = 48 &+ rem / 10; i -= 1
            buf[i] = 46; i -= 1
            var p = pounds
            var group = 0
            for _ in 0..<nd {
                if group == 3 { buf[i] = 44; i -= 1; group = 0 }
                buf[i] = 48 &+ UInt8(truncatingIfNeeded: p % 10)
                p /= 10
                i -= 1
                group += 1
            }
            buf[i - 1] = 0xC2 // UTF-8 for "£" (U+00A3)
            buf[i] = 0xA3
            if neg { buf[0] = 45 }
            return total
        }
    }

    /// Format exact integer pence as plain 2-decimal string for RTI XML (`350_000 -> "3500.00"`).
    public static func rtiDecimal(_ pence: Int64) -> String {
        let neg = pence < 0
        let absVal: UInt64 = pence.magnitude
        let pounds = absVal / 100
        let rem = UInt8(truncatingIfNeeded: absVal % 100)

        var nd = 1
        var t = pounds
        while t >= 10 { t /= 10; nd += 1 }
        let total = (neg ? 1 : 0) + nd + 3

        return String(unsafeUninitializedCapacity: total) { buf in
            var i = total - 1
            buf[i] = 48 &+ rem % 10; i -= 1
            buf[i] = 48 &+ rem / 10; i -= 1
            buf[i] = 46; i -= 1
            var p = pounds
            for _ in 0..<nd {
                buf[i] = 48 &+ UInt8(truncatingIfNeeded: p % 10)
                p /= 10
                i -= 1
            }
            if neg { buf[0] = 45 }
            return total
        }
    }

    /// Format basis points as a percentage string (`500 -> "5.0%"`, `185 -> "1.85%"`).
    public static func bpsPercent(_ bps: Int64) -> String {
        let whole = bps / 100
        let frac = abs(bps % 100)
        if frac % 10 == 0 {
            return "\(whole).\(frac / 10)%"
        }
        let fracStr = frac < 10 ? "0\(frac)" : "\(frac)"
        return "\(whole).\(fracStr)%"
    }

    /// Parse a user-entered pounds string (`"3500"`, `"£3,500.50"`, `"-490.50"`) into exact integer pence.
    /// Uses pure integer string parsing — never floating point.
    public static func parsePoundsToPence(_ raw: String) -> Int64? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "£", with: "")
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty else { return nil }

        var slice = cleaned[...]
        var negative = false
        if slice.first == "-" {
            negative = true
            slice = slice.dropFirst()
        } else if slice.first == "+" {
            slice = slice.dropFirst()
        }
        guard !slice.isEmpty else { return nil }

        let parts = slice.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }

        let wholePart = parts[0]
        let fracPart: Substring = parts.count == 2 ? parts[1] : ""
        guard !wholePart.isEmpty || !fracPart.isEmpty else { return nil }

        var wholePounds: Int64 = 0
        for scalar in wholePart.unicodeScalars {
            guard scalar.value >= 48 && scalar.value <= 57 else { return nil }
            let digit = Int64(scalar.value - 48)
            let (mul, overflow1) = wholePounds.multipliedReportingOverflow(by: 10)
            guard !overflow1 else { return nil }
            let (add, overflow2) = mul.addingReportingOverflow(digit)
            guard !overflow2 else { return nil }
            wholePounds = add
        }

        var fracDigits: [Int64] = []
        fracDigits.reserveCapacity(fracPart.count)
        for scalar in fracPart.unicodeScalars {
            guard scalar.value >= 48 && scalar.value <= 57 else { return nil }
            fracDigits.append(Int64(scalar.value - 48))
        }

        var penceFrac: Int64 = 0
        if fracDigits.count >= 1 { penceFrac += fracDigits[0] * 10 }
        if fracDigits.count >= 2 { penceFrac += fracDigits[1] }
        if fracDigits.count >= 3 && fracDigits[2] >= 5 {
            penceFrac += 1
        }

        let (basePence, overflow3) = wholePounds.multipliedReportingOverflow(by: 100)
        guard !overflow3 else { return nil }
        let (totalPence, overflow4) = basePence.addingReportingOverflow(penceFrac)
        guard !overflow4 else { return nil }

        return negative ? -totalPence : totalPence
    }
}

private extension Substring {
    func trimmingWhitespace() -> Substring {
        var s = self
        while let first = s.first, first.isWhitespace { s = s.dropFirst() }
        while let last = s.last, last.isWhitespace { s = s.dropLast() }
        return s
    }
}

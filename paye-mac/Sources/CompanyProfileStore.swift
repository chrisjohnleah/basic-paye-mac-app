import AppKit
import Foundation
import SwiftUI

// MARK: - Classic Print Accent Presets & Hex Parsing

public enum BrandAccentPreset: String, CaseIterable, Identifiable, Sendable {
    case deepSlate = "#142447"
    case forest = "#14532D"
    case burgundy = "#7F1D1D"
    case charcoal = "#1F2937"
    case royal = "#1E3A8A"

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .deepSlate: return "Deep Slate"
        case .forest: return "Forest"
        case .burgundy: return "Burgundy"
        case .charcoal: return "Charcoal"
        case .royal: return "Royal"
        }
    }

    public var hex: String { rawValue }

    public var color: Color {
        AccentHexColor.color(fromHex: rawValue)
    }
}

public enum AccentHexColor {
    public static let defaultHex = BrandAccentPreset.deepSlate.hex

    public struct RGB: Equatable, Sendable {
        public let red: Double
        public let green: Double
        public let blue: Double
    }

    /// Parses `#RRGGBB` or `RRGGBB` into normalized sRGB components in `0...1`.
    public static func parseRGB(_ hex: String) -> RGB? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6 else { return nil }
        for scalar in cleaned.unicodeScalars {
            let v = scalar.value
            let isHex = (v >= 48 && v <= 57) || (v >= 65 && v <= 70) || (v >= 97 && v <= 102)
            if !isHex { return nil }
        }
        guard let value = UInt32(cleaned, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return RGB(red: r, green: g, blue: b)
    }

    /// Returns canonical uppercase `#RRGGBB`, or `nil` if invalid.
    public static func normalizeHex(_ hex: String) -> String? {
        guard let rgb = parseRGB(hex) else { return nil }
        let r = Int((rgb.red * 255.0).rounded())
        let g = Int((rgb.green * 255.0).rounded())
        let b = Int((rgb.blue * 255.0).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    /// Resolves a SwiftUI `Color` from a hex string, falling back to Deep Slate `#142447`.
    public static func color(fromHex hex: String) -> Color {
        let rgb = parseRGB(hex) ?? parseRGB(defaultHex)!
        return Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1.0)
    }

    /// Converts a SwiftUI `Color` into canonical uppercase `#RRGGBB`.
    public static func hexString(from color: Color) -> String {
        guard let srgb = NSColor(color).usingColorSpace(.sRGB) else {
            return defaultHex
        }
        let r = max(0, min(255, Int((srgb.redComponent * 255.0).rounded())))
        let g = max(0, min(255, Int((srgb.greenComponent * 255.0).rounded())))
        let b = max(0, min(255, Int((srgb.blueComponent * 255.0).rounded())))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

// MARK: - Company Profile Model

public struct CompanyProfile: Codable, Equatable, Sendable {
    public var companyName: String
    public var payeRef: String
    public var accountsOfficeRef: String
    public var addressLine1: String
    public var addressLine2: String
    public var postcode: String
    public var paymentMethodLabel: String
    public var payslipFooterNote: String
    public var accentHex: String
    public var logoFilename: String?

    public init(
        companyName: String = "Albion Precision Engineering Ltd",
        payeRef: String = "120/AB12345",
        accountsOfficeRef: String = "120PA00012345",
        addressLine1: String = "14 St Ann's Square",
        addressLine2: String = "Manchester",
        postcode: String = "M2 7HQ",
        paymentMethodLabel: String = "Bank transfer (BACS)",
        payslipFooterNote: String = "",
        accentHex: String = AccentHexColor.defaultHex,
        logoFilename: String? = nil
    ) {
        self.companyName = companyName
        self.payeRef = payeRef
        self.accountsOfficeRef = accountsOfficeRef
        self.addressLine1 = addressLine1
        self.addressLine2 = addressLine2
        self.postcode = postcode
        self.paymentMethodLabel = paymentMethodLabel
        self.payslipFooterNote = payslipFooterNote
        self.accentHex = accentHex
        self.logoFilename = logoFilename
    }

    private enum CodingKeys: String, CodingKey {
        case companyName
        case payeRef
        case accountsOfficeRef
        case addressLine1
        case addressLine2
        case postcode
        case paymentMethodLabel
        case payslipFooterNote
        case accentHex
        case logoFilename
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = CompanyProfile()
        companyName = try c.decodeIfPresent(String.self, forKey: .companyName) ?? defaults.companyName
        payeRef = try c.decodeIfPresent(String.self, forKey: .payeRef) ?? defaults.payeRef
        accountsOfficeRef = try c.decodeIfPresent(String.self, forKey: .accountsOfficeRef) ?? defaults.accountsOfficeRef
        addressLine1 = try c.decodeIfPresent(String.self, forKey: .addressLine1) ?? defaults.addressLine1
        addressLine2 = try c.decodeIfPresent(String.self, forKey: .addressLine2) ?? defaults.addressLine2
        postcode = try c.decodeIfPresent(String.self, forKey: .postcode) ?? defaults.postcode
        paymentMethodLabel = try c.decodeIfPresent(String.self, forKey: .paymentMethodLabel) ?? defaults.paymentMethodLabel
        payslipFooterNote = try c.decodeIfPresent(String.self, forKey: .payslipFooterNote) ?? defaults.payslipFooterNote
        accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex) ?? defaults.accentHex
        logoFilename = try c.decodeIfPresent(String.self, forKey: .logoFilename)
    }

    public var formattedAddressLines: [String] {
        [addressLine1, addressLine2, postcode]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public var formattedAddress: String {
        formattedAddressLines.joined(separator: ", ")
    }

    public var effectivePaymentMethodLabel: String {
        let trimmed = paymentMethodLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Bank transfer (BACS)" : trimmed
    }

    public var effectiveFooterNote: String? {
        let trimmed = payslipFooterNote.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public var accentColor: Color {
        AccentHexColor.color(fromHex: accentHex)
    }

    public var normalizedAccentHex: String {
        AccentHexColor.normalizeHex(accentHex) ?? AccentHexColor.defaultHex
    }

    public func toFpsEmployerInfo() -> FpsEmployerInfo {
        let (officeNo, officeRef) = RtiXmlGenerator.splitPayeRef(payeRef)
        return FpsEmployerInfo(
            taxOfficeNumber: officeNo.isEmpty ? "120" : officeNo,
            taxOfficeReference: officeRef.isEmpty ? "AB12345" : officeRef,
            accountsOfficeRef: accountsOfficeRef.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "120PA00012345"
                : accountsOfficeRef.trimmingCharacters(in: .whitespacesAndNewlines),
            employerName: companyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Example Employer Ltd"
                : companyName.trimmingCharacters(in: .whitespacesAndNewlines),
            addressLine: formattedAddress,
            periodEndDate: TaxYear2026.endDate
        )
    }
}

// MARK: - Persistent Saved Employee Roster Model

public struct SavedEmployee: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var fullName: String
    public var payrollId: String
    public var nino: String
    public var taxCode: String
    public var w1m1: Bool
    public var niCategory: NiCategory
    public var directorAnnual: Bool
    public var studentLoan: StudentLoanPlan
    public var postgradLoan: Bool
    public var frequency: PayFrequency
    public var grossPayPence: Int64
    public var pensionScheme: PensionScheme
    public var pensionBasis: PensionBasis
    public var pensionEeBps: Int64
    public var pensionErBps: Int64
    public var ytdTaxablePayPence: Int64
    public var ytdTaxPaidPence: Int64
    public var ytdNiPayPence: Int64
    public var ytdEeNiPence: Int64
    public var ytdErNiPence: Int64

    public init(
        id: UUID = UUID(),
        fullName: String,
        payrollId: String,
        nino: String = "",
        taxCode: String = "1257L",
        w1m1: Bool = false,
        niCategory: NiCategory = .A,
        directorAnnual: Bool = false,
        studentLoan: StudentLoanPlan = .none,
        postgradLoan: Bool = false,
        frequency: PayFrequency = .monthly,
        grossPayPence: Int64 = 350_000,
        pensionScheme: PensionScheme = .reliefAtSource,
        pensionBasis: PensionBasis = .qualifyingEarnings,
        pensionEeBps: Int64 = 500,
        pensionErBps: Int64 = 300,
        ytdTaxablePayPence: Int64 = 0,
        ytdTaxPaidPence: Int64 = 0,
        ytdNiPayPence: Int64 = 0,
        ytdEeNiPence: Int64 = 0,
        ytdErNiPence: Int64 = 0
    ) {
        self.id = id
        self.fullName = fullName
        self.payrollId = payrollId
        self.nino = nino
        self.taxCode = taxCode
        self.w1m1 = w1m1
        self.niCategory = niCategory
        self.directorAnnual = directorAnnual
        self.studentLoan = studentLoan
        self.postgradLoan = postgradLoan
        self.frequency = frequency
        self.grossPayPence = grossPayPence
        self.pensionScheme = pensionScheme
        self.pensionBasis = pensionBasis
        self.pensionEeBps = pensionEeBps
        self.pensionErBps = pensionErBps
        self.ytdTaxablePayPence = ytdTaxablePayPence
        self.ytdTaxPaidPence = ytdTaxPaidPence
        self.ytdNiPayPence = ytdNiPayPence
        self.ytdEeNiPence = ytdEeNiPence
        self.ytdErNiPence = ytdErNiPence
    }

    public var niCategoryLetter: String {
        niCategory.rawValue
    }

    public var splitName: (title: String, forename: String, surname: String) {
        let tokens = fullName
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !tokens.isEmpty else { return ("", "Employee", "") }
        let knownTitles: Set<String> = ["mr", "mrs", "ms", "miss", "mx", "dr", "prof"]
        var index = 0
        var title = ""
        if tokens.count >= 2 && knownTitles.contains(tokens[0].lowercased().replacingOccurrences(of: ".", with: "")) {
            title = tokens[0]
            index = 1
        }
        let remaining = Array(tokens[index...])
        if remaining.isEmpty {
            return ("", title, "")
        } else if remaining.count == 1 {
            return (title, remaining[0], "")
        } else {
            let fore = remaining[0]
            let sur = remaining.dropFirst().joined(separator: " ")
            return (title, fore, sur)
        }
    }

    public func toFpsEmployeeInfo(paymentDate: String) -> FpsEmployeeInfo {
        let parts = splitName
        return FpsEmployeeInfo(
            payrollId: payrollId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "EMP001" : payrollId,
            nino: nino,
            title: parts.title,
            forename: parts.forename,
            surname: parts.surname,
            dob: "1990-05-15",
            gender: "U",
            paymentDate: paymentDate,
            hoursWorked: "C"
        )
    }

    public func toPayslipInput(periodNumber: Int64) -> PayslipInput {
        let clampedPeriod = max(1, min(periodNumber, frequency.periodsPerYear))
        return PayslipInput(
            grossPayPence: grossPayPence,
            frequency: frequency,
            periodNumber: clampedPeriod,
            taxCode: taxCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            w1m1: w1m1,
            ytdTaxablePayPence: ytdTaxablePayPence,
            ytdTaxPaidPence: ytdTaxPaidPence,
            niCategory: niCategory,
            directorMethod: directorAnnual ? .annual : .nonDirector,
            ytdNiPayPence: ytdNiPayPence,
            ytdEeNiPence: ytdEeNiPence,
            ytdErNiPence: ytdErNiPence,
            studentLoan: studentLoan,
            postgradLoan: postgradLoan,
            pensionScheme: pensionScheme,
            pensionBasis: pensionBasis,
            pensionEeBps: pensionEeBps,
            pensionErBps: pensionErBps
        )
    }

    public static func fromImported(_ emp: ImportedEmployee, preservingId existingId: UUID? = nil, fallbackGrossPayPence: Int64? = nil) -> SavedEmployee {
        let scheme: PensionScheme
        let eeBps: Int64
        let erBps: Int64
        if emp.ytdPensionNotPaidPence > 0 {
            scheme = .reliefAtSource
            eeBps = 500
            erBps = 300
        } else if emp.ytdPensionPaidPence > 0 {
            scheme = .netPay
            eeBps = 500
            erBps = 300
        } else {
            scheme = .none
            eeBps = 0
            erBps = 0
        }

        let gross = emp.suggestedGrossPayPence ?? fallbackGrossPayPence ?? 0

        return SavedEmployee(
            id: existingId ?? UUID(),
            fullName: emp.fullName.isEmpty ? "Employee #\(emp.id)" : emp.fullName,
            payrollId: emp.payrollId.isEmpty ? "EMP\(emp.id)" : emp.payrollId,
            nino: emp.nino,
            taxCode: emp.taxCode.isEmpty ? "1257L" : emp.taxCode,
            w1m1: emp.w1m1,
            niCategory: emp.parsedNiCategory,
            directorAnnual: emp.parsedDirectorMethod == .annual,
            studentLoan: emp.parsedStudentLoan,
            postgradLoan: emp.postgradLoan,
            frequency: emp.parsedFrequency,
            grossPayPence: gross,
            pensionScheme: scheme,
            pensionBasis: .qualifyingEarnings,
            pensionEeBps: eeBps,
            pensionErBps: erBps,
            ytdTaxablePayPence: emp.ytdPayPence,
            ytdTaxPaidPence: emp.ytdTaxPence,
            ytdNiPayPence: emp.ytdNiPayPence,
            ytdEeNiPence: emp.ytdEeNiPence,
            ytdErNiPence: emp.ytdErNiPence
        )
    }
}

// MARK: - Session Snapshot Model

public struct SessionSnapshot: Codable, Equatable, Sendable {
    public var lastPayDate: String
    public var lastPeriodNumber: Int
    public var lastSelectedEmployeeId: UUID?

    public init(
        lastPayDate: String = "2026-04-30",
        lastPeriodNumber: Int = 1,
        lastSelectedEmployeeId: UUID? = nil
    ) {
        self.lastPayDate = lastPayDate
        self.lastPeriodNumber = lastPeriodNumber
        self.lastSelectedEmployeeId = lastSelectedEmployeeId
    }
}

// MARK: - Persistence Errors

public enum CompanyProfileStoreError: Error, LocalizedError, Sendable {
    case unreadableLogoFile(String)
    case unsupportedLogoFormat(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableLogoFile(let name):
            return "Could not read logo image \"\(name)\". Choose a valid PNG, JPEG, HEIC, TIFF, or PDF file."
        case .unsupportedLogoFormat(let ext):
            return "Unsupported logo file format \".\(ext)\". Supported formats: PNG, JPEG, HEIC, TIFF, PDF."
        }
    }
}

// MARK: - Local JSON Persistence Store (Application Support Only — Never Touches ~/HMRC/)

public struct CompanyProfileStore: Sendable {
    public let baseDirectory: URL

    public static let allowedLogoExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "tif", "tiff", "pdf"
    ]

    public static var defaultBaseDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("BasicPAYENative", isDirectory: true)
    }

    public init(baseDirectory: URL = CompanyProfileStore.defaultBaseDirectory) {
        self.baseDirectory = baseDirectory
    }

    public var profileFileURL: URL {
        baseDirectory.appendingPathComponent("company-profile.json")
    }

    public var rosterFileURL: URL {
        baseDirectory.appendingPathComponent("saved-roster.json")
    }

    public var sessionFileURL: URL {
        baseDirectory.appendingPathComponent("session-snapshot.json")
    }

    private func ensureBaseDirectory() throws {
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    // MARK: Company Profile

    public func loadProfile() -> CompanyProfile {
        guard let data = try? Data(contentsOf: profileFileURL),
              let decoded = try? JSONDecoder().decode(CompanyProfile.self, from: data)
        else {
            return CompanyProfile()
        }
        return decoded
    }

    public func saveProfile(_ profile: CompanyProfile) throws {
        try ensureBaseDirectory()
        let data = try Self.makeEncoder().encode(profile)
        try data.write(to: profileFileURL, options: .atomic)
    }

    // MARK: Company Logo

    public func logoURL(for profile: CompanyProfile) -> URL? {
        guard let filename = profile.logoFilename?.trimmingCharacters(in: .whitespacesAndNewlines),
              !filename.isEmpty,
              !filename.contains("/"),
              !filename.contains("..")
        else {
            return nil
        }
        let url = baseDirectory.appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func loadLogoData(for profile: CompanyProfile) -> Data? {
        guard let url = logoURL(for: profile) else { return nil }
        return try? Data(contentsOf: url)
    }

    @discardableResult
    public func importLogo(from sourceURL: URL, into profile: inout CompanyProfile) throws -> URL {
        let ext = sourceURL.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.allowedLogoExtensions.contains(ext) else {
            throw CompanyProfileStoreError.unsupportedLogoFormat(ext.isEmpty ? "unknown" : ext)
        }
        let imageData: Data
        do {
            imageData = try Data(contentsOf: sourceURL)
        } catch {
            throw CompanyProfileStoreError.unreadableLogoFile(sourceURL.lastPathComponent)
        }
        guard !imageData.isEmpty, NSImage(data: imageData) != nil else {
            throw CompanyProfileStoreError.unreadableLogoFile(sourceURL.lastPathComponent)
        }

        try ensureBaseDirectory()

        // Remove any previous stored logo with a different extension
        if let oldUrl = logoURL(for: profile) {
            try? FileManager.default.removeItem(at: oldUrl)
        }

        let targetFilename = "company-logo.\(ext)"
        let targetURL = baseDirectory.appendingPathComponent(targetFilename)
        try imageData.write(to: targetURL, options: .atomic)

        profile.logoFilename = targetFilename
        try saveProfile(profile)
        return targetURL
    }

    public func removeLogo(from profile: inout CompanyProfile) throws {
        if let existing = logoURL(for: profile) {
            try? FileManager.default.removeItem(at: existing)
        }
        profile.logoFilename = nil
        try saveProfile(profile)
    }

    // MARK: Saved Employee Roster CRUD

    public func loadRoster() -> [SavedEmployee] {
        guard let data = try? Data(contentsOf: rosterFileURL),
              let decoded = try? JSONDecoder().decode([SavedEmployee].self, from: data)
        else {
            return []
        }
        return decoded
    }

    public func saveRoster(_ employees: [SavedEmployee]) throws {
        try ensureBaseDirectory()
        let data = try Self.makeEncoder().encode(employees)
        try data.write(to: rosterFileURL, options: .atomic)
    }

    @discardableResult
    public func save(_ employee: SavedEmployee) throws -> [SavedEmployee] {
        var roster = loadRoster()
        if let idx = roster.firstIndex(where: { $0.id == employee.id }) {
            roster[idx] = employee
        } else {
            roster.append(employee)
        }
        try saveRoster(roster)
        return roster
    }

    @discardableResult
    public func delete(id: UUID) throws -> [SavedEmployee] {
        var roster = loadRoster()
        roster.removeAll { $0.id == id }
        try saveRoster(roster)
        return roster
    }

    @discardableResult
    public func importFromHmrcSnapshot(_ snapshot: PayrollSnapshot) throws -> [SavedEmployee] {
        var roster = loadRoster()
        for emp in snapshot.employees {
            let pid = emp.payrollId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !pid.isEmpty,
               let idx = roster.firstIndex(where: { $0.payrollId.caseInsensitiveCompare(pid) == .orderedSame }) {
                let existing = roster[idx]
                roster[idx] = SavedEmployee.fromImported(
                    emp,
                    preservingId: existing.id,
                    fallbackGrossPayPence: existing.grossPayPence
                )
            } else {
                roster.append(SavedEmployee.fromImported(emp))
            }
        }
        try saveRoster(roster)
        return roster
    }

    // MARK: Session Snapshot

    public func loadSession() -> SessionSnapshot? {
        guard let data = try? Data(contentsOf: sessionFileURL),
              let decoded = try? JSONDecoder().decode(SessionSnapshot.self, from: data)
        else {
            return nil
        }
        return decoded
    }

    public func saveSession(_ session: SessionSnapshot) throws {
        try ensureBaseDirectory()
        let data = try Self.makeEncoder().encode(session)
        try data.write(to: sessionFileURL, options: .atomic)
    }
}

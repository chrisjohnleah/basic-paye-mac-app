import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Navigation Destination & Supporting Models

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case calculator
    case employees
    case payslip
    case rtiXml
    case company

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calculator: return "Calculator"
        case .employees: return "Employees"
        case .payslip: return "Payslip"
        case .rtiXml: return "RTI XML"
        case .company: return "Company"
        }
    }

    var icon: String {
        switch self {
        case .calculator: return "sterlingsign.circle"
        case .employees: return "person.2"
        case .payslip: return "doc.text"
        case .rtiXml: return "chevron.left.forwardslash.chevron.right"
        case .company: return "building.2"
        }
    }

    var shortcutDigit: KeyEquivalent {
        switch self {
        case .calculator: return "1"
        case .employees: return "2"
        case .payslip: return "3"
        case .rtiXml: return "4"
        case .company: return "5"
        }
    }
}

enum EmployeeListSource: String, CaseIterable, Identifiable {
    case savedRoster = "Saved Roster"
    case hmrcImport = "HMRC Import"

    var id: String { rawValue }
}

enum PayInputBasis: String, CaseIterable, Identifiable {
    case perPeriod = "Per Period"
    case annual = "Annual"

    var id: String { rawValue }
}

struct AddEmployeeDraft: Equatable {
    var fullName: String = ""
    var payrollId: String = ""
    var nino: String = ""
    var taxCode: String = "1257L"
    var w1m1: Bool = false
    var niCategory: NiCategory = .A
    var directorAnnual: Bool = false
    var frequency: PayFrequency = .monthly
    var grossPayText: String = "3500.00"
    var studentLoan: StudentLoanPlan = .none
    var postgradLoan: Bool = false
    var pensionScheme: PensionScheme = .reliefAtSource

    var parsedGrossPence: Int64? {
        guard let p = MoneyFormat.parsePoundsToPence(grossPayText), p >= 0 else { return nil }
        return p
    }

    var isTaxCodeValid: Bool {
        (try? PayrollEngine.parseTaxCode(taxCode, w1m1: w1m1)) != nil
    }

    var canSave: Bool {
        !fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && parsedGrossPence != nil
            && isTaxCodeValid
    }
}

struct ExportToast: Equatable, Identifiable {
    let id: UUID
    let message: String
    let url: URL
    let revealURLs: [URL]
}

// MARK: - UK 2026-27 Tax Calendar Helpers

@MainActor
enum UkTaxCalendar2026 {
    private static let gregorian: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return cal
    }()

    static let isoDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = gregorian
        df.locale = Locale(identifier: "en_GB")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private static let shortDayMonthFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = gregorian
        df.locale = Locale(identifier: "en_GB")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "d MMM"
        return df
    }()

    private static let taxYearStart: Date = {
        var c = DateComponents()
        c.year = 2026
        c.month = 4
        c.day = 6
        return gregorian.date(from: c) ?? Date()
    }()

    private static let monthRanges: [String] = [
        "6 Apr – 5 May",
        "6 May – 5 Jun",
        "6 Jun – 5 Jul",
        "6 Jul – 5 Aug",
        "6 Aug – 5 Sep",
        "6 Sep – 5 Oct",
        "6 Oct – 5 Nov",
        "6 Nov – 5 Dec",
        "6 Dec – 5 Jan",
        "6 Jan – 5 Feb",
        "6 Feb – 5 Mar",
        "6 Mar – 5 Apr",
    ]

    static func periodDateRange(frequency: PayFrequency, period: Int) -> String {
        switch frequency {
        case .monthly:
            let idx = max(0, min(period - 1, monthRanges.count - 1))
            return monthRanges[idx]
        case .weekly:
            let clamped = max(1, min(period, 52))
            let startOffset = (clamped - 1) * 7
            let start = gregorian.date(byAdding: .day, value: startOffset, to: taxYearStart) ?? taxYearStart
            let end = gregorian.date(byAdding: .day, value: startOffset + 6, to: taxYearStart) ?? start
            return "\(shortDayMonthFormatter.string(from: start)) – \(shortDayMonthFormatter.string(from: end))"
        }
    }

    static func parseIsoDate(_ raw: String) -> Date {
        isoDateFormatter.date(from: raw) ?? defaultPayDate
    }

    static func formatIsoDate(_ date: Date) -> String {
        isoDateFormatter.string(from: date)
    }

    static let defaultPayDate: Date = {
        var c = DateComponents()
        c.year = 2026
        c.month = 4
        c.day = 30
        return gregorian.date(from: c) ?? Date()
    }()

    static func taxPeriod(for date: Date, frequency: PayFrequency) -> Int {
        let days = gregorian.dateComponents([.day], from: taxYearStart, to: date).day ?? 0
        if days < 0 { return 1 }
        switch frequency {
        case .weekly:
            return max(1, min(52, (days / 7) + 1))
        case .monthly:
            let comps = gregorian.dateComponents([.year, .month, .day], from: date)
            let y = comps.year ?? 2026
            let m = comps.month ?? 4
            let d = comps.day ?? 6
            var monthIndex = (y - 2026) * 12 + (m - 4) + (d >= 6 ? 1 : 0)
            monthIndex = max(1, min(12, monthIndex))
            return monthIndex
        }
    }
}

// MARK: - Shared App State

@MainActor
final class PayrollAppState: ObservableObject {
    let store: CompanyProfileStore
    private var isHydrating: Bool = false

    @Published var selectedSection: AppSection = .calculator
    @Published var columnVisibility: NavigationSplitViewVisibility = .all
    @Published var showInspector: Bool = true

    // Persistent Company Profile & Branding (Application Support JSON — never touches ~/HMRC/)
    @Published var companyProfile: CompanyProfile {
        didSet {
            guard !isHydrating, companyProfile != oldValue else { return }
            employer = companyProfile.toFpsEmployerInfo()
            scheduleProfileSave()
        }
    }
    @Published var companyLogoImage: NSImage?

    // Persistent Saved Employee Roster
    @Published var savedRoster: [SavedEmployee] = []
    @Published var selectedSavedEmployeeId: SavedEmployee.ID?
    @Published var loadedSavedEmployeeId: UUID? {
        didSet {
            guard !isHydrating, loadedSavedEmployeeId != oldValue else { return }
            persistSessionSnapshot()
        }
    }
    @Published var employeeListSource: EmployeeListSource = .savedRoster
    @Published var savedEmployeeSortOrder: [KeyPathComparator<SavedEmployee>] = [
        KeyPathComparator(\SavedEmployee.fullName)
    ]
    @Published var showAddEmployeeSheet: Bool = false
    @Published var addEmployeeDraft: AddEmployeeDraft = AddEmployeeDraft()
    @Published var savedToRosterRecently: Bool = false

    // Employer & Employee Context
    @Published var employer = FpsEmployerInfo()
    @Published var employee = FpsEmployeeInfo() {
        didSet {
            guard !isHydrating, employee.paymentDate != oldValue.paymentDate else { return }
            persistSessionSnapshot()
        }
    }
    @Published var loadedEmployeeId: Int64?

    // Calculator Inputs (HMRC 2026-27 £3,500/mo worked example by default)
    @Published var payInputBasis: PayInputBasis = .perPeriod
    @Published var grossPayText: String = "3500.00"
    @Published var needsGrossPayPrompt: Bool = false
    @Published var frequency: PayFrequency = .monthly {
        didSet {
            if periodNumber > Int(frequency.periodsPerYear) {
                periodNumber = Int(frequency.periodsPerYear)
            }
        }
    }
    @Published var periodNumber: Int = 1 {
        didSet {
            guard !isHydrating, periodNumber != oldValue else { return }
            persistSessionSnapshot()
        }
    }
    @Published var taxCodeText: String = "1257L"
    @Published var w1m1: Bool = false
    @Published var niCategory: NiCategory = .A
    @Published var directorAnnual: Bool = false
    @Published var studentLoan: StudentLoanPlan = .plan2
    @Published var postgradLoan: Bool = false
    @Published var pensionScheme: PensionScheme = .reliefAtSource
    @Published var pensionBasis: PensionBasis = .qualifyingEarnings
    @Published var pensionEeBps: Int64 = 500
    @Published var pensionErBps: Int64 = 300

    // Optional YTD Carry-Forward
    @Published var ytdTaxablePayPence: Int64 = 0
    @Published var ytdTaxPaidPence: Int64 = 0
    @Published var ytdNiPayPence: Int64 = 0
    @Published var ytdEeNiPence: Int64 = 0
    @Published var ytdErNiPence: Int64 = 0

    // YTD Editable Strings (synced with exact pence)
    @Published var ytdTaxablePayText: String = "0.00"
    @Published var ytdTaxPaidText: String = "0.00"
    @Published var ytdNiPayText: String = "0.00"
    @Published var ytdEeNiText: String = "0.00"
    @Published var ytdErNiText: String = "0.00"

    // Persistent Workspace UI State
    @Published var showPayeeDetails: Bool = false
    @Published var showYtdDetails: Bool = false
    @Published var employeeSortOrder: [KeyPathComparator<ImportedEmployee>] = [
        KeyPathComparator(\ImportedEmployee.fullName)
    ]
    @Published var payslipFitToWidth: Bool = true

    // HMRC Import & Employees Table State
    @Published var snapshot: PayrollSnapshot?
    @Published var searchQuery: String = ""
    @Published var selectedEmployeeTableId: ImportedEmployee.ID?
    @Published var importErrorMessage: String?

    // Global Alert & Export Toast Feedback
    @Published var activeAlertTitle: String = ""
    @Published var activeAlertMessage: String?
    @Published var exportToast: ExportToast?
    @Published var xmlCopiedRecently: Bool = false

    private var toastDismissTask: Task<Void, Never>?

    /// Non-published memo for the RTI XML tab (owned here so SwiftUI body re-evaluations never re-tokenise).
    let xmlRenderCache = XmlRenderCache()

    // Debounced disk writes: keystrokes never block on JSON encode + atomic file write.
    private var profileSaveTask: Task<Void, Never>?
    private var sessionSaveTask: Task<Void, Never>?
    private var pendingProfileSave = false
    private var pendingSessionSave = false
    private var terminationObserver: NSObjectProtocol?

    private func scheduleProfileSave() {
        pendingProfileSave = true
        profileSaveTask?.cancel()
        profileSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            self.flushPendingSaves()
        }
    }

    private func scheduleSessionSave() {
        pendingSessionSave = true
        sessionSaveTask?.cancel()
        sessionSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            self.flushPendingSaves()
        }
    }

    /// Writes any debounced edits immediately (also called on app termination so nothing is lost).
    func flushPendingSaves() {
        if pendingProfileSave {
            pendingProfileSave = false
            try? store.saveProfile(companyProfile)
        }
        if pendingSessionSave {
            pendingSessionSave = false
            let session = SessionSnapshot(
                lastPayDate: employee.paymentDate,
                lastPeriodNumber: periodNumber,
                lastSelectedEmployeeId: loadedSavedEmployeeId
            )
            try? store.saveSession(session)
        }
    }

    init(store: CompanyProfileStore = CompanyProfileStore()) {
        self.store = store
        let loadedProfile = store.loadProfile()
        self.companyProfile = loadedProfile
        self.employer = loadedProfile.toFpsEmployerInfo()
        if let logoData = store.loadLogoData(for: loadedProfile) {
            self.companyLogoImage = NSImage(data: logoData)
        }
        let loadedRoster = store.loadRoster()
        self.savedRoster = loadedRoster
        self.selectedSavedEmployeeId = loadedRoster.first?.id

        self.isHydrating = true
        if let session = store.loadSession() {
            self.employee.paymentDate = session.lastPayDate
            if let lastId = session.lastSelectedEmployeeId,
               let match = loadedRoster.first(where: { $0.id == lastId }) {
                self.applySavedEmployee(match, paymentDate: session.lastPayDate)
            }
            let maxPeriod = Int(self.frequency.periodsPerYear)
            self.periodNumber = max(1, min(session.lastPeriodNumber, maxPeriod))
        }
        self.isHydrating = false

        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushPendingSaves() }
        }
    }

    private func persistSessionSnapshot() {
        scheduleSessionSave()
    }

    private func applySavedEmployee(_ emp: SavedEmployee, paymentDate: String) {
        loadedSavedEmployeeId = emp.id
        loadedEmployeeId = nil
        employee = emp.toFpsEmployeeInfo(paymentDate: paymentDate)
        taxCodeText = emp.taxCode.isEmpty ? "1257L" : emp.taxCode
        w1m1 = emp.w1m1
        niCategory = emp.niCategory
        directorAnnual = emp.directorAnnual
        studentLoan = emp.studentLoan
        postgradLoan = emp.postgradLoan
        frequency = emp.frequency
        payInputBasis = .perPeriod
        pensionScheme = emp.pensionScheme
        pensionBasis = emp.pensionBasis
        pensionEeBps = emp.pensionEeBps
        pensionErBps = emp.pensionErBps

        if emp.grossPayPence > 0 {
            grossPayText = MoneyFormat.rtiDecimal(emp.grossPayPence)
            needsGrossPayPrompt = false
        } else {
            grossPayText = ""
            needsGrossPayPrompt = true
        }

        ytdTaxablePayPence = emp.ytdTaxablePayPence
        ytdTaxPaidPence = emp.ytdTaxPaidPence
        ytdNiPayPence = emp.ytdNiPayPence
        ytdEeNiPence = emp.ytdEeNiPence
        ytdErNiPence = emp.ytdErNiPence
        syncYtdTextsFromPence()
    }

    // MARK: Computed Validation & Live Calculation

    var parsedEnteredPence: Int64? {
        guard let p = MoneyFormat.parsePoundsToPence(grossPayText), p >= 0 else { return nil }
        return p
    }

    var parsedGrossPence: Int64? {
        guard let entered = parsedEnteredPence else { return nil }
        switch payInputBasis {
        case .perPeriod:
            return entered
        case .annual:
            let periods = frequency.periodsPerYear
            guard periods > 0 else { return entered }
            // Exact half-up integer pence rounding
            return (entered * 2 + periods) / (2 * periods)
        }
    }

    var equivalentPayCaption: String? {
        guard let entered = parsedEnteredPence, let periodPence = parsedGrossPence else { return nil }
        switch payInputBasis {
        case .perPeriod:
            let annualPence = entered * frequency.periodsPerYear
            return "\(MoneyFormat.gbp(annualPence)) / year"
        case .annual:
            let unit = frequency == .monthly ? "month" : "week"
            return "\(MoneyFormat.gbp(periodPence)) / \(unit)"
        }
    }

    var grossValidationError: String? {
        if grossPayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && needsGrossPayPrompt {
            return nil
        }
        return parsedGrossPence == nil ? "Enter a valid GBP amount (e.g. 3500.00)." : nil
    }

    var parsedTaxCodeResult: Result<TaxCode, CalcError> {
        do {
            return .success(try PayrollEngine.parseTaxCode(taxCodeText, w1m1: w1m1))
        } catch let err as CalcError {
            return .failure(err)
        } catch {
            return .failure(.invalidTaxCode(taxCodeText))
        }
    }

    var taxCodeError: String? {
        if case .failure(let err) = parsedTaxCodeResult {
            return err.localizedDescription
        }
        return nil
    }

    var taxCodeExplanation: String? {
        guard case .success(let tc) = parsedTaxCodeResult else { return nil }
        let region = tc.region.badgeLabel
        let basisSuffix = tc.w1m1 ? " · Non-cumulative (W1/M1)" : ""
        switch tc.kind {
        case .standardAllowance(let num):
            let allowancePounds = formatWholePounds(num * 10)
            return "\(region) · \(allowancePounds) personal allowance\(basisSuffix)"
        case .kCode(let num):
            let addedPounds = formatWholePounds(num * 10)
            return "\(region) · +\(addedPounds) added to taxable pay (K code)\(basisSuffix)"
        case .zeroAllowance:
            return "\(region) · £0 personal allowance\(basisSuffix)"
        case .flatRate(let pct):
            return "\(region) · Flat \(pct)% tax on all pay\(basisSuffix)"
        case .noTax:
            return "No Income Tax deducted (NT)"
        }
    }

    var hasNonZeroYtd: Bool {
        ytdTaxablePayPence != 0 || ytdTaxPaidPence != 0 || ytdNiPayPence != 0 || ytdEeNiPence != 0 || ytdErNiPence != 0
    }

    var currentPayslipInput: PayslipInput {
        PayslipInput(
            grossPayPence: parsedGrossPence ?? 0,
            frequency: frequency,
            periodNumber: Int64(max(1, min(periodNumber, Int(frequency.periodsPerYear)))),
            taxCode: taxCodeText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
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

    var currentCalculation: Result<PayslipResult, CalcError> {
        guard let gross = parsedGrossPence else {
            return .failure(.invalidTaxCode("Invalid gross pay"))
        }
        var input = currentPayslipInput
        input.grossPayPence = gross
        do {
            return .success(try PayrollEngine.calculatePayslip(input))
        } catch let err as CalcError {
            return .failure(err)
        } catch {
            return .failure(.invalidTaxCode(taxCodeText))
        }
    }

    var latestValidResult: PayslipResult? {
        if case .success(let res) = currentCalculation { return res }
        return nil
    }

    var generatedFpsXml: String {
        guard let result = latestValidResult else {
            return "<!-- Fix Gross Pay or Tax Code to generate RTI FPS XML preview. -->\n"
        }
        return RtiXmlGenerator.renderFpsPreviewXml(
            employer: employer,
            employee: employee,
            input: currentPayslipInput,
            result: result
        )
    }

    var filteredEmployees: [ImportedEmployee] {
        guard let snapshot else { return [] }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return snapshot.employees }
        return snapshot.employees.filter { emp in
            emp.fullName.lowercased().contains(q)
                || emp.payrollId.lowercased().contains(q)
                || emp.taxCode.lowercased().contains(q)
                || emp.niLetter.lowercased().contains(q)
                || emp.nino.lowercased().contains(q)
        }
    }

    var filteredSavedRoster: [SavedEmployee] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return savedRoster }
        return savedRoster.filter { emp in
            emp.fullName.lowercased().contains(q)
                || emp.payrollId.lowercased().contains(q)
                || emp.taxCode.lowercased().contains(q)
                || emp.niCategory.rawValue.lowercased().contains(q)
                || emp.nino.lowercased().contains(q)
        }
    }

    var selectedTableEmployee: ImportedEmployee? {
        guard let id = selectedEmployeeTableId, let snapshot else { return nil }
        return snapshot.employees.first { $0.id == id }
    }

    var selectedSavedEmployee: SavedEmployee? {
        guard let id = selectedSavedEmployeeId else { return nil }
        return savedRoster.first { $0.id == id }
    }

    var effectiveEmployeeListSource: EmployeeListSource {
        if snapshot == nil {
            return .savedRoster
        }
        if savedRoster.isEmpty {
            return .hmrcImport
        }
        return employeeListSource
    }

    var canBatchExportPayslips: Bool {
        switch effectiveEmployeeListSource {
        case .savedRoster:
            return !savedRoster.isEmpty
        case .hmrcImport:
            return !(snapshot?.employees.isEmpty ?? true)
        }
    }

    var batchExportCount: Int {
        switch effectiveEmployeeListSource {
        case .savedRoster:
            return savedRoster.count
        case .hmrcImport:
            return snapshot?.employees.count ?? 0
        }
    }

    // MARK: Actions

    func setPayInputBasis(_ newBasis: PayInputBasis) {
        guard newBasis != payInputBasis else { return }
        if let currentPence = parsedEnteredPence {
            let periods = frequency.periodsPerYear
            switch (payInputBasis, newBasis) {
            case (.perPeriod, .annual):
                grossPayText = MoneyFormat.rtiDecimal(currentPence * periods)
            case (.annual, .perPeriod):
                let periodPence = (currentPence * 2 + periods) / (2 * periods)
                grossPayText = MoneyFormat.rtiDecimal(periodPence)
            default:
                break
            }
        }
        payInputBasis = newBasis
    }

    func resetToHmrcExample() {
        loadedEmployeeId = nil
        loadedSavedEmployeeId = nil
        employer = companyProfile.toFpsEmployerInfo()
        employee = FpsEmployeeInfo()
        payInputBasis = .perPeriod
        grossPayText = "3500.00"
        needsGrossPayPrompt = false
        frequency = .monthly
        periodNumber = 1
        taxCodeText = "1257L"
        w1m1 = false
        niCategory = .A
        directorAnnual = false
        studentLoan = .plan2
        postgradLoan = false
        pensionScheme = .reliefAtSource
        pensionBasis = .qualifyingEarnings
        pensionEeBps = 500
        pensionErBps = 300
        clearYtd()
    }

    func clearYtd() {
        ytdTaxablePayPence = 0
        ytdTaxPaidPence = 0
        ytdNiPayPence = 0
        ytdEeNiPence = 0
        ytdErNiPence = 0
        syncYtdTextsFromPence()
    }

    func syncYtdTextsFromPence() {
        ytdTaxablePayText = MoneyFormat.rtiDecimal(ytdTaxablePayPence)
        ytdTaxPaidText = MoneyFormat.rtiDecimal(ytdTaxPaidPence)
        ytdNiPayText = MoneyFormat.rtiDecimal(ytdNiPayPence)
        ytdEeNiText = MoneyFormat.rtiDecimal(ytdEeNiPence)
        ytdErNiText = MoneyFormat.rtiDecimal(ytdErNiPence)
    }

    func showError(title: String, message: String) {
        activeAlertTitle = title
        activeAlertMessage = message
    }

    func showExportToast(for url: URL) {
        showToast(message: "Saved \(url.lastPathComponent)", url: url, revealURLs: [url])
    }

    func showBatchExportToast(count: Int, folderURL: URL, exportedURLs: [URL]) {
        let label = count == 1 ? "Saved 1 payslip" : "Saved \(count) payslips"
        showToast(
            message: label,
            url: folderURL,
            revealURLs: exportedURLs.isEmpty ? [folderURL] : exportedURLs
        )
    }

    private func showToast(message: String, url: URL, revealURLs: [URL]) {
        toastDismissTask?.cancel()
        let toast = ExportToast(id: UUID(), message: message, url: url, revealURLs: revealURLs)
        exportToast = toast
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, let self, self.exportToast?.id == toast.id else { return }
            self.exportToast = nil
        }
    }

    func dismissExportToast() {
        toastDismissTask?.cancel()
        exportToast = nil
    }

    // MARK: Company Logo & Persistent Roster Actions

    func chooseCompanyLogoPanel() {
        let panel = NSOpenPanel()
        panel.title = "Choose Company Logo"
        panel.message = "Stored locally in Application Support for payslip headers."
        panel.prompt = "Choose Logo"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            var updated = companyProfile
            try store.importLogo(from: url, into: &updated)
            isHydrating = true
            companyProfile = updated
            employer = updated.toFpsEmployerInfo()
            isHydrating = false
            if let data = store.loadLogoData(for: updated) {
                companyLogoImage = NSImage(data: data)
            }
        } catch {
            showError(title: "Could Not Import Logo", message: error.localizedDescription)
        }
    }

    func removeCompanyLogo() {
        do {
            var updated = companyProfile
            try store.removeLogo(from: &updated)
            isHydrating = true
            companyProfile = updated
            employer = updated.toFpsEmployerInfo()
            isHydrating = false
            companyLogoImage = nil
        } catch {
            showError(title: "Could Not Remove Logo", message: error.localizedDescription)
        }
    }

    func saveCurrentCalculatorToRoster() {
        let name = employee.fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        let pid = employee.payrollId.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = SavedEmployee(
            id: loadedSavedEmployeeId ?? UUID(),
            fullName: name.isEmpty ? "Employee" : name,
            payrollId: pid.isEmpty ? nextPayrollId() : pid,
            nino: employee.nino.trimmingCharacters(in: .whitespacesAndNewlines),
            taxCode: taxCodeText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            w1m1: w1m1,
            niCategory: niCategory,
            directorAnnual: directorAnnual,
            studentLoan: studentLoan,
            postgradLoan: postgradLoan,
            frequency: frequency,
            grossPayPence: parsedGrossPence ?? 0,
            pensionScheme: pensionScheme,
            pensionBasis: pensionBasis,
            pensionEeBps: pensionEeBps,
            pensionErBps: pensionErBps,
            ytdTaxablePayPence: ytdTaxablePayPence,
            ytdTaxPaidPence: ytdTaxPaidPence,
            ytdNiPayPence: ytdNiPayPence,
            ytdEeNiPence: ytdEeNiPence,
            ytdErNiPence: ytdErNiPence
        )

        do {
            savedRoster = try store.save(record)
            loadedSavedEmployeeId = record.id
            selectedSavedEmployeeId = record.id
            savedToRosterRecently = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.6))
                self?.savedToRosterRecently = false
            }
        } catch {
            showError(title: "Could Not Save Employee", message: error.localizedDescription)
        }
    }

    func addSavedEmployee(_ employeeRecord: SavedEmployee, loadIntoCalculator: Bool = false) {
        do {
            savedRoster = try store.save(employeeRecord)
            selectedSavedEmployeeId = employeeRecord.id
            employeeListSource = .savedRoster
            if loadIntoCalculator {
                loadSavedEmployeeIntoCalculator(employeeRecord, navigateTo: .calculator)
            }
        } catch {
            showError(title: "Could Not Save Employee", message: error.localizedDescription)
        }
    }

    func deleteSavedEmployee(id: UUID) {
        do {
            savedRoster = try store.delete(id: id)
            if selectedSavedEmployeeId == id {
                selectedSavedEmployeeId = savedRoster.first?.id
            }
            if loadedSavedEmployeeId == id {
                loadedSavedEmployeeId = nil
            }
        } catch {
            showError(title: "Could Not Delete Employee", message: error.localizedDescription)
        }
    }

    func loadSavedEmployeeIntoCalculator(_ emp: SavedEmployee, navigateTo destination: AppSection = .calculator) {
        employer = companyProfile.toFpsEmployerInfo()
        isHydrating = true
        let payDateStr = employee.paymentDate.isEmpty ? "2026-04-30" : employee.paymentDate
        applySavedEmployee(emp, paymentDate: payDateStr)
        let payDate = UkTaxCalendar2026.parseIsoDate(payDateStr)
        periodNumber = UkTaxCalendar2026.taxPeriod(for: payDate, frequency: frequency)
        isHydrating = false
        persistSessionSnapshot()
        selectedSection = destination
    }

    func importCurrentSnapshotToRoster() {
        guard let snapshot else { return }
        do {
            savedRoster = try store.importFromHmrcSnapshot(snapshot)
            selectedSavedEmployeeId = savedRoster.first?.id
            employeeListSource = .savedRoster
        } catch {
            showError(title: "Could Not Import to Roster", message: error.localizedDescription)
        }
    }

    func openAddEmployeeSheet() {
        var draft = AddEmployeeDraft()
        draft.payrollId = nextPayrollId()
        addEmployeeDraft = draft
        showAddEmployeeSheet = true
    }

    func nextPayrollId() -> String {
        let existing = Set(savedRoster.map { $0.payrollId.uppercased() })
        var n = savedRoster.count + 1
        while existing.contains(String(format: "EMP%03d", n)) {
            n += 1
        }
        return String(format: "EMP%03d", n)
    }

    func loadSampleCompany() {
        let sample = SampleCompany.snapshot()
        snapshot = sample
        importErrorMessage = nil
        if let firstEmployer = sample.employers.first {
            employer = firstEmployer.toFpsEmployerInfo()
        }
        selectedEmployeeTableId = sample.employees.first?.id
        employeeListSource = .hmrcImport
    }

    func loadDefaultHmrcDatabase() {
        if let path = HmrcImporter.firstExistingDefaultPath() {
            importDatabase(at: path)
        } else {
            let msg = "No HMRC database found in ~/HMRC/. Choose Open HMRC sqlite3.db… or load sample data."
            importErrorMessage = msg
            showError(title: "HMRC Database Not Found", message: msg)
        }
    }

    func openHmrcDatabasePanel() {
        let panel = NSOpenPanel()
        panel.title = "Open HMRC Basic PAYE Tools Database"
        panel.message = "Opened strictly read-only. HMRC files are never modified."
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "db") ?? .data,
            UTType(filenameExtension: "sqlite") ?? .data,
            UTType(filenameExtension: "sqlite3") ?? .data,
        ]
        let defaultDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("HMRC/payetools-rti")
        if FileManager.default.fileExists(atPath: defaultDir.path) {
            panel.directoryURL = defaultDir
        }
        if panel.runModal() == .OK, let url = panel.url {
            importDatabase(at: url.path)
        }
    }

    func importDatabase(at path: String) {
        do {
            let loaded = try HmrcImporter.importDatabase(at: path)
            snapshot = loaded
            importErrorMessage = nil
            if let firstEmployer = loaded.employers.first {
                employer = firstEmployer.toFpsEmployerInfo()
            }
            selectedEmployeeTableId = loaded.employees.first?.id
            employeeListSource = .hmrcImport
            selectedSection = .employees
        } catch {
            importErrorMessage = error.localizedDescription
            showError(title: "Could Not Open HMRC Database", message: error.localizedDescription)
        }
    }

    func loadEmployeeIntoCalculator(_ emp: ImportedEmployee, navigateTo destination: AppSection = .calculator) {
        loadedEmployeeId = emp.id
        loadedSavedEmployeeId = nil
        if let matchEmployer = snapshot?.employers.first(where: { $0.id == emp.employerId }) ?? snapshot?.employers.first {
            employer = matchEmployer.toFpsEmployerInfo()
        }
        let defaultDateStr = emp.ytdPayPence > 0 ? "2026-06-30" : "2026-04-30"
        employee = emp.toFpsEmployeeInfo(paymentDate: defaultDateStr)
        taxCodeText = emp.taxCode.isEmpty ? "1257L" : emp.taxCode
        w1m1 = emp.w1m1
        niCategory = NiCategory.parse(emp.niLetter) ?? .A
        directorAnnual = emp.isDirector && emp.nicMethod.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "AN"
        studentLoan = StudentLoanPlan.parse(emp.studentLoanPlan)
        postgradLoan = emp.postgradLoan
        frequency = emp.parsedFrequency
        payInputBasis = .perPeriod

        if let suggested = emp.suggestedGrossPayPence, suggested > 0 {
            grossPayText = MoneyFormat.rtiDecimal(suggested)
            needsGrossPayPrompt = false
        } else {
            grossPayText = ""
            needsGrossPayPrompt = true
        }

        // Carry forward all 5 HMRC YTD figures cleanly
        ytdTaxablePayPence = emp.ytdPayPence
        ytdTaxPaidPence = emp.ytdTaxPence
        ytdNiPayPence = emp.ytdNiPayPence
        ytdEeNiPence = emp.ytdEeNiPence
        ytdErNiPence = emp.ytdErNiPence
        syncYtdTextsFromPence()

        let payDate = UkTaxCalendar2026.parseIsoDate(employee.paymentDate)
        periodNumber = UkTaxCalendar2026.taxPeriod(for: payDate, frequency: frequency)
        selectedSection = destination
    }

    func copyFpsXmlToPasteboard() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(generatedFpsXml, forType: .string)
        xmlCopiedRecently = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            xmlCopiedRecently = false
        }
    }

    func exportFpsXmlToFile() {
        let panel = NSSavePanel()
        panel.title = "Export RTI FPS XML Preview"
        let safeId = employee.payrollId.isEmpty ? "EMP001" : employee.payrollId
        panel.nameFieldStringValue = "FPS-2026-27-\(safeId).xml"
        panel.allowedContentTypes = [.xml]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try generatedFpsXml.write(to: url, atomically: true, encoding: .utf8)
            showExportToast(for: url)
        } catch {
            showError(title: "Could Not Export XML", message: error.localizedDescription)
        }
    }

    func exportPayslipPdf() {
        guard let result = latestValidResult else { return }
        let panel = NSSavePanel()
        panel.title = "Export Payslip PDF"
        let safeId = employee.payrollId.isEmpty ? "EMP001" : employee.payrollId
        panel.nameFieldStringValue = "Payslip-\(safeId)-2026-27-P\(periodNumber).pdf"
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let wrotePdf = renderPayslipPdf(
            employer: employer,
            companyProfile: companyProfile,
            logoImage: companyLogoImage,
            employee: employee,
            input: currentPayslipInput,
            result: result,
            ytdPayPence: ytdTaxablePayPence + result.taxablePayPence,
            ytdTaxPence: ytdTaxPaidPence + result.payeTaxPence,
            ytdEeNiPence: ytdEeNiPence + result.employeeNiPence,
            to: url
        )

        if wrotePdf {
            showExportToast(for: url)
        } else {
            showError(
                title: "Could Not Export Payslip PDF",
                message: "Unable to create PDF at \"\(url.lastPathComponent)\". Check write permissions and try again."
            )
        }
    }

    func exportAllPayslipsPdf() {
        let useHmrc = effectiveEmployeeListSource == .hmrcImport
        let payDateStr = employee.paymentDate.isEmpty ? "2026-04-30" : employee.paymentDate
        let payDate = UkTaxCalendar2026.parseIsoDate(payDateStr)

        let employeesToExport: [SavedEmployee]
        let exportEmployer: FpsEmployerInfo
        if useHmrc, let snapshot {
            employeesToExport = snapshot.employees.map { SavedEmployee.fromImported($0) }
            exportEmployer = snapshot.employers.first?.toFpsEmployerInfo() ?? companyProfile.toFpsEmployerInfo()
        } else {
            employeesToExport = savedRoster
            exportEmployer = companyProfile.toFpsEmployerInfo()
        }

        guard !employeesToExport.isEmpty else {
            showError(
                title: "No Employees to Export",
                message: "Add employees to your roster or open an HMRC database before batch exporting payslips."
            )
            return
        }

        let panel = NSOpenPanel()
        panel.title = "Export All Payslips PDF"
        panel.message = "Choose a folder to save \(employeesToExport.count) branded 2026–27 PDF payslips."
        panel.prompt = "Export PDFs"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let folderURL = panel.url else { return }

        var exportedURLs: [URL] = []
        var skippedNames: [String] = []
        var usedFilenames: Set<String> = []

        for emp in employeesToExport {
            let period = Int64(UkTaxCalendar2026.taxPeriod(for: payDate, frequency: emp.frequency))
            let input = emp.toPayslipInput(periodNumber: period)
            guard let result = try? PayrollEngine.calculatePayslip(input) else {
                skippedNames.append(emp.fullName)
                continue
            }
            let empInfo = emp.toFpsEmployeeInfo(paymentDate: payDateStr)
            let safeId = sanitizeFilenameComponent(emp.payrollId.isEmpty ? "EMP" : emp.payrollId)
            let safeName = sanitizeFilenameComponent(emp.fullName.isEmpty ? "Employee" : emp.fullName)
            var baseName = "Payslip-\(safeId)-\(safeName)-2026-27-P\(period)"
            var suffix = 2
            while usedFilenames.contains(baseName.lowercased()) {
                baseName = "Payslip-\(safeId)-\(safeName)-2026-27-P\(period)-\(suffix)"
                suffix += 1
            }
            usedFilenames.insert(baseName.lowercased())
            let fileURL = folderURL.appendingPathComponent("\(baseName).pdf")

            let ok = renderPayslipPdf(
                employer: exportEmployer,
                companyProfile: companyProfile,
                logoImage: companyLogoImage,
                employee: empInfo,
                input: input,
                result: result,
                ytdPayPence: emp.ytdTaxablePayPence + result.taxablePayPence,
                ytdTaxPence: emp.ytdTaxPaidPence + result.payeTaxPence,
                ytdEeNiPence: emp.ytdEeNiPence + result.employeeNiPence,
                to: fileURL
            )
            if ok {
                exportedURLs.append(fileURL)
            } else {
                skippedNames.append(emp.fullName)
            }
        }

        if !exportedURLs.isEmpty {
            showBatchExportToast(count: exportedURLs.count, folderURL: folderURL, exportedURLs: exportedURLs)
        }
        if !skippedNames.isEmpty {
            showError(
                title: exportedURLs.isEmpty ? "Could Not Export Payslips" : "Some Payslips Skipped",
                message: "Could not generate PDF for: \(skippedNames.joined(separator: ", ")). Check their tax code and write permissions."
            )
        }
    }

    private func renderPayslipPdf(
        employer: FpsEmployerInfo,
        companyProfile: CompanyProfile,
        logoImage: NSImage?,
        employee: FpsEmployeeInfo,
        input: PayslipInput,
        result: PayslipResult,
        ytdPayPence: Int64,
        ytdTaxPence: Int64,
        ytdEeNiPence: Int64,
        to url: URL
    ) -> Bool {
        let sheet = PayslipPaperView(
            employer: employer,
            companyProfile: companyProfile,
            logoImage: logoImage,
            employee: employee,
            input: input,
            result: result,
            ytdPayPence: ytdPayPence,
            ytdTaxPence: ytdTaxPence,
            ytdEeNiPence: ytdEeNiPence
        )
        .frame(width: 595, height: 842)
        .environment(\.colorScheme, .light)

        var wrotePdf = false
        let renderer = ImageRenderer(content: sheet)
        renderer.proposedSize = ProposedViewSize(width: 595, height: 842)
        renderer.render { size, renderInContext in
            var box = CGRect(origin: .zero, size: size)
            guard let consumer = CGDataConsumer(url: url as CFURL),
                  let pdfContext = CGContext(consumer: consumer, mediaBox: &box, nil)
            else { return }
            pdfContext.beginPDFPage(nil)
            renderInContext(pdfContext)
            pdfContext.endPDFPage()
            pdfContext.closePDF()
            wrotePdf = true
        }
        return wrotePdf
    }

    private func sanitizeFilenameComponent(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(cleaned)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
        return collapsed.isEmpty ? "Employee" : collapsed
    }

    func printPayslip() {
        guard let result = latestValidResult else { return }
        let sheet = PayslipPaperView(
            employer: employer,
            companyProfile: companyProfile,
            logoImage: companyLogoImage,
            employee: employee,
            input: currentPayslipInput,
            result: result,
            ytdPayPence: ytdTaxablePayPence + result.taxablePayPence,
            ytdTaxPence: ytdTaxPaidPence + result.payeTaxPence,
            ytdEeNiPence: ytdEeNiPence + result.employeeNiPence
        )
        .frame(width: 595, height: 842)
        .environment(\.colorScheme, .light)

        let hosting = NSHostingView(rootView: sheet)
        hosting.frame = CGRect(x: 0, y: 0, width: 595, height: 842)
        hosting.layoutSubtreeIfNeeded()

        let printInfo = NSPrintInfo.shared.copy() as! NSPrintInfo
        printInfo.paperSize = NSSize(width: 595, height: 842)
        printInfo.topMargin = 18
        printInfo.bottomMargin = 18
        printInfo.leftMargin = 18
        printInfo.rightMargin = 18
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .fit

        let op = NSPrintOperation(view: hosting, printInfo: printInfo)
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        if let window = NSApp.keyWindow {
            op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
    }

    private func formatWholePounds(_ pounds: Int64) -> String {
        let neg = pounds < 0
        let raw = String(abs(pounds))
        var out = ""
        let n = raw.count
        for (idx, ch) in raw.enumerated() {
            if idx > 0 && (n - idx) % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return "\(neg ? "-" : "")£\(out)"
    }
}

// MARK: - Root Window (Pure Native macOS NavigationSplitView)

struct RootContentView: View {
    @ObservedObject var state: PayrollAppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView(columnVisibility: $state.columnVisibility) {
            List(selection: Binding<AppSection?>(
                get: { state.selectedSection },
                set: { if let next = $0 { state.selectedSection = next } }
            )) {
                Section("Payroll 2026–27") {
                    ForEach(AppSection.allCases) { section in
                        Label(section.title, systemImage: section.icon)
                            .tag(section)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 185, ideal: 210, max: 245)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    HStack(spacing: 6) {
                        Text("Tax Year 2026–27 · Read-Only")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
        } detail: {
            switch state.selectedSection {
            case .calculator:
                CalculatorWorkspaceView(state: state)
            case .employees:
                EmployeesWorkspaceView(state: state)
            case .payslip:
                PayslipWorkspaceView(state: state)
            case .rtiXml:
                RtiXmlWorkspaceView(state: state)
            case .company:
                CompanyBrandingView(state: state, isSettingsWindow: false)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .overlay(alignment: .bottom) {
            if let toast = state.exportToast {
                ExportToastBanner(toast: toast) {
                    state.dismissExportToast()
                }
                .padding(.bottom, 18)
                .padding(.horizontal, 24)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(
            reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.25, bounce: 0.0),
            value: state.exportToast?.id
        )
        .alert(
            state.activeAlertTitle.isEmpty ? "Payroll Notice" : state.activeAlertTitle,
            isPresented: Binding(
                get: { state.activeAlertMessage != nil },
                set: { if !$0 { state.activeAlertMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                state.activeAlertMessage = nil
            }
        } message: {
            Text(state.activeAlertMessage ?? "")
        }
    }
}

private struct ExportToastBanner: View {
    let toast: ExportToast
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.secondary)

            Text(toast.message)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)

            Divider()
                .frame(height: 14)

            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(toast.revealURLs)
            }
            .buttonStyle(.link)
            .font(.callout)

            Button("Open") {
                NSWorkspace.shared.open(toast.url)
            }
            .buttonStyle(.link)
            .font(.callout)

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
    }
}

private struct EmployeeSwitcherMenu: View {
    @ObservedObject var state: PayrollAppState
    let destination: AppSection

    private var hasAnyEmployees: Bool {
        !state.savedRoster.isEmpty || !(state.snapshot?.employees.isEmpty ?? true)
    }

    var body: some View {
        if hasAnyEmployees {
            Menu {
                if !state.savedRoster.isEmpty {
                    Section("Saved Roster") {
                        ForEach(state.savedRoster) { emp in
                            Button {
                                state.loadSavedEmployeeIntoCalculator(emp, navigateTo: destination)
                            } label: {
                                if state.loadedSavedEmployeeId == emp.id {
                                    Label("\(emp.fullName) (\(emp.payrollId))", systemImage: "checkmark")
                                } else {
                                    Text("\(emp.fullName) (\(emp.payrollId))")
                                }
                            }
                        }
                    }
                }
                if let employees = state.snapshot?.employees, !employees.isEmpty {
                    Section("HMRC Import (Read-Only)") {
                        ForEach(employees) { emp in
                            Button {
                                state.loadEmployeeIntoCalculator(emp, navigateTo: destination)
                            } label: {
                                if state.loadedEmployeeId == emp.id {
                                    Label("\(emp.fullName) (\(emp.payrollId))", systemImage: "checkmark")
                                } else {
                                    Text("\(emp.fullName) (\(emp.payrollId))")
                                }
                            }
                        }
                    }
                }
            } label: {
                Label(state.employee.fullName, systemImage: "person.crop.circle")
            }
            .help("Switch active employee from your saved roster or loaded HMRC database")
        }
    }
}

// MARK: - 1. Calculator View (Native Grouped Form + Native Inspector)

struct CalculatorWorkspaceView: View {
    @ObservedObject var state: PayrollAppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let commonTaxCodes = ["1257L", "S1257L", "C1257L", "BR", "0T", "NT"]

    private var payDateBinding: Binding<Date> {
        Binding(
            get: { UkTaxCalendar2026.parseIsoDate(state.employee.paymentDate) },
            set: { newDate in
                state.employee.paymentDate = UkTaxCalendar2026.formatIsoDate(newDate)
                state.periodNumber = UkTaxCalendar2026.taxPeriod(for: newDate, frequency: state.frequency)
            }
        )
    }

    var body: some View {
        Form {
            Section("Earnings") {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("Gross Pay") {
                        HStack(spacing: 8) {
                            HStack(spacing: 4) {
                                Text("£")
                                    .foregroundStyle(.secondary)
                                TextField(
                                    state.needsGrossPayPrompt ? "Enter pay" : "3500.00",
                                    text: $state.grossPayText
                                )
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .frame(width: 112)
                                .onChange(of: state.grossPayText) { _, newValue in
                                    if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        state.needsGrossPayPrompt = false
                                    }
                                }
                            }

                            Picker("Pay Basis", selection: Binding(
                                get: { state.payInputBasis },
                                set: { state.setPayInputBasis($0) }
                            )) {
                                ForEach(PayInputBasis.allCases) { basis in
                                    Text(basis.rawValue).tag(basis)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 146)
                            .help("Enter either per-period gross pay or annual salary; exact period pence are calculated automatically.")
                        }
                    }

                    if state.needsGrossPayPrompt && state.grossPayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("Enter this period's gross pay for \(state.employee.fullName).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let err = state.grossValidationError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if let equiv = state.equivalentPayCaption {
                        HStack {
                            Spacer()
                            Text("Equivalent: \(equiv)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Picker("Pay Frequency", selection: $state.frequency) {
                    ForEach(PayFrequency.allCases) { freq in
                        Text(freq.label).tag(freq)
                    }
                }
                .pickerStyle(.segmented)

                Stepper(
                    value: $state.periodNumber,
                    in: 1...Int(state.frequency.periodsPerYear)
                ) {
                    LabeledContent(state.frequency == .monthly ? "Tax Month" : "Tax Week") {
                        Text("\(state.frequency.periodUnitName) \(state.periodNumber) · \(UkTaxCalendar2026.periodDateRange(frequency: state.frequency, period: state.periodNumber))")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .help("UK 2026–27 tax year runs 6 April 2026 to 5 April 2027.")
            }

            Section("Tax & National Insurance") {
                VStack(alignment: .leading, spacing: 5) {
                    LabeledContent("Tax Code") {
                        HStack(spacing: 6) {
                            TextField("1257L", text: $state.taxCodeText)
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .font(.system(.body, design: .monospaced))
                                .frame(width: 96)

                            Menu {
                                ForEach(commonTaxCodes, id: \.self) { code in
                                    Button(code) {
                                        state.taxCodeText = code
                                    }
                                }
                            } label: {
                                Image(systemName: "chevron.down.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .help("Choose a common 2026–27 UK tax code")
                        }
                    }

                    if let err = state.taxCodeError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if let decoded = state.taxCodeExplanation {
                        Text(decoded)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle("Week 1 / Month 1 (Non-Cumulative)", isOn: $state.w1m1)
                    .help("Emergency / non-cumulative basis: taxes this period alone, ignoring year-to-date pay and preventing tax refunds.")

                Picker("NI Category", selection: $state.niCategory) {
                    ForEach(NiCategory.allCases) { cat in
                        Text(cat.displayTitle).tag(cat)
                    }
                }

                Toggle("Director (Annual NI Method)", isOn: $state.directorAnnual)
                    .help("Calculates NI cumulatively against the full £12,570 annual threshold; employee NI stays £0 until YTD pay crosses the threshold.")
            }

            Section("Loans & Workplace Pension") {
                VStack(alignment: .leading, spacing: 4) {
                    Picker("Student Loan", selection: $state.studentLoan) {
                        ForEach(StudentLoanPlan.allCases) { plan in
                            Text(plan.label).tag(plan)
                        }
                    }
                    .help(studentLoanHelpText)

                    if state.studentLoan != .none {
                        let threshold = MoneyFormat.gbp(state.studentLoan.thresholdPence(for: state.frequency))
                        let unit = state.frequency == .monthly ? "month" : "week"
                        Text("\(state.studentLoan.label) · 9% over \(threshold) / \(unit)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle("Postgraduate Loan (6%)", isOn: $state.postgradLoan)
                    .help("6% on earnings above £1,750/month (£403.84/week), rounded down to whole pounds.")

                VStack(alignment: .leading, spacing: 4) {
                    Picker("Pension Scheme", selection: $state.pensionScheme) {
                        ForEach(PensionScheme.allCases) { scheme in
                            Text(scheme.rawValue).tag(scheme)
                        }
                    }
                    .help("Relief at Source deducts 80% after tax and the provider adds 20% HMRC relief; Net Pay deducts 100% before Income Tax.")

                    if let hint = pensionSchemeHint {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if state.pensionScheme != .none {
                    Picker("Pensionable Earnings", selection: $state.pensionBasis) {
                        ForEach(PensionBasis.allCases) { basis in
                            Text(basis.rawValue).tag(basis)
                        }
                    }
                    .help("2026–27 Qualifying Earnings band: £520–£4,189/month (£120–£967/week). Total Pay applies contributions to full gross pay.")

                    Stepper(value: $state.pensionEeBps, in: 0...4000, step: 50) {
                        LabeledContent("Employee Contribution") {
                            Text(formatBps(state.pensionEeBps))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }

                    Stepper(value: $state.pensionErBps, in: 0...4000, step: 50) {
                        LabeledContent("Employer Contribution") {
                            Text(formatBps(state.pensionErBps))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                DisclosureGroup(isExpanded: $state.showPayeeDetails) {
                    LabeledContent("Employee Name") {
                        HStack(spacing: 8) {
                            TextField("Forename", text: $state.employee.forename)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 110)
                            TextField("Surname", text: $state.employee.surname)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 120)
                        }
                    }

                    LabeledContent("Payroll ID") {
                        TextField("EMP001", text: $state.employee.payrollId)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 120)
                    }

                    DatePicker("Pay Date", selection: payDateBinding, displayedComponents: .date)
                        .datePickerStyle(.field)

                    LabeledContent("Employer Name") {
                        TextField("Company Ltd", text: $state.companyProfile.companyName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 238)
                    }

                    LabeledContent("PAYE Reference") {
                        TextField("120/AB12345", text: $state.companyProfile.payeRef)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 140)
                    }
                } label: {
                    HStack {
                        Text("Payee & Employer")
                            .fontWeight(.medium)
                        Spacer()
                        Text("\(state.employee.fullName) · \(state.employee.paymentDate)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                DisclosureGroup(isExpanded: $state.showYtdDetails) {
                    YtdPenceField(label: "Taxable Pay YTD", text: $state.ytdTaxablePayText, pence: $state.ytdTaxablePayPence)
                    YtdPenceField(label: "Income Tax Paid YTD", text: $state.ytdTaxPaidText, pence: $state.ytdTaxPaidPence)
                    YtdPenceField(label: "NI-able Pay YTD", text: $state.ytdNiPayText, pence: $state.ytdNiPayPence)
                    YtdPenceField(label: "Employee NI YTD", text: $state.ytdEeNiText, pence: $state.ytdEeNiPence)
                    YtdPenceField(label: "Employer NI YTD", text: $state.ytdErNiText, pence: $state.ytdErNiPence)

                    if state.hasNonZeroYtd {
                        HStack {
                            Spacer()
                            Button("Clear Prior YTD") {
                                state.clearYtd()
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        }
                    }
                } label: {
                    HStack {
                        Text("Prior Year-to-Date (Optional)")
                            .fontWeight(.medium)
                        Spacer()
                        if state.hasNonZeroYtd {
                            Text("YTD Pay \(MoneyFormat.gbp(state.ytdTaxablePayPence))")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        } else {
                            Text("£0.00")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .animation(
            reduceMotion ? nil : .spring(duration: 0.22, bounce: 0.0),
            value: state.pensionScheme
        )
        .inspector(isPresented: $state.showInspector) {
            StatementInspectorView(state: state)
                .inspectorColumnWidth(min: 330, ideal: 370, max: 420)
        }
        .navigationTitle("Calculator")
        .navigationSubtitle("\(state.employee.fullName) · \(state.employer.employerName)")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                EmployeeSwitcherMenu(state: state, destination: .calculator)

                Button {
                    state.saveCurrentCalculatorToRoster()
                } label: {
                    Label(
                        state.savedToRosterRecently ? "Saved" : "Save to Roster",
                        systemImage: state.savedToRosterRecently ? "checkmark" : "person.badge.plus"
                    )
                    .contentTransition(.symbolEffect(.replace))
                }
                .help("Save this employee's pay, tax code, pension, and YTD setup to your persistent staff roster")

                Button {
                    state.resetToHmrcExample()
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                }
                .help("Reset to HMRC £3,500/month example (⇧⌘R)")

                Button {
                    state.exportPayslipPdf()
                } label: {
                    Label("Export PDF", systemImage: "square.and.arrow.up")
                }
                .disabled(state.latestValidResult == nil)
                .help("Export Payslip PDF (⇧⌘E)")

                Button {
                    state.showInspector.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.trailing")
                }
                .help("Toggle Statement Inspector (⌥⌘I)")
            }
        }
    }

    private var studentLoanHelpText: String {
        if state.studentLoan == .none {
            return "Select a UK Student Loan plan if HMRC issued an SL1 start notice (9% above plan threshold)."
        }
        let threshold = MoneyFormat.gbp(state.studentLoan.thresholdPence(for: state.frequency))
        let unit = state.frequency == .monthly ? "month" : "week"
        return "\(state.studentLoan.label): 9% on earnings above \(threshold)/\(unit), rounded down to whole pounds."
    }

    private var pensionSchemeHint: String? {
        switch state.pensionScheme {
        case .none:
            return nil
        case .reliefAtSource:
            return "NEST / People's Pension default: deducted after tax; provider claims 20% basic-rate relief."
        case .netPay:
            return "Deducted before Income Tax; full tax relief at your marginal rate."
        }
    }

    private func formatBps(_ bps: Int64) -> String {
        let whole = bps / 100
        let frac = bps % 100
        return frac == 0 ? "\(whole)%" : "\(whole).\(frac / 10)%"
    }
}

private struct YtdPenceField: View {
    let label: String
    @Binding var text: String
    @Binding var pence: Int64

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 4) {
                Text("£")
                    .foregroundStyle(.secondary)
                TextField("0.00", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 112)
                    .onChange(of: text) { _, newValue in
                        if let parsed = MoneyFormat.parsePoundsToPence(newValue) {
                            pence = parsed
                        }
                    }
                    .onSubmit {
                        text = MoneyFormat.rtiDecimal(pence)
                    }
            }
        }
    }
}

// MARK: - Statement Inspector (Optical Hero + Pinned Translucent Footer)

private struct StatementInspectorView: View {
    @ObservedObject var state: PayrollAppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let res = state.latestValidResult {
                    // Optical Net Pay Hero
                    VStack(alignment: .leading, spacing: 4) {
                        Text("NET TAKE-HOME")
                            .font(.caption)
                            .fontWeight(.medium)
                            .tracking(0.6)
                            .foregroundStyle(.secondary)

                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            opticalHeroAmount(res.netPayPence)
                                .contentTransition(.numericText(value: Double(res.netPayPence)))
                                .animation(
                                    reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.28, bounce: 0.0),
                                    value: res.netPayPence
                                )

                            Text(state.frequency == .monthly ? "/ month" : "/ week")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        if let contextLine = takeHomeContextLine(res) {
                            Text(contextLine)
                                .font(.system(size: 11))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 2)

                    Divider()

                    // Employee Statement
                    VStack(spacing: 8) {
                        LedgerRow(label: "Gross Pay", amount: res.grossPayPence)

                        LedgerRow(
                            label: payeLabel(res),
                            amount: -res.payeTaxPence,
                            muted: res.payeTaxPence == 0
                        )

                        LedgerRow(
                            label: "Employee NI (Cat \(state.niCategory.rawValue))",
                            amount: -res.employeeNiPence,
                            muted: res.employeeNiPence == 0
                        )

                        if res.studentLoanPence > 0 {
                            LedgerRow(
                                label: "Student Loan (\(state.studentLoan.label))",
                                amount: -res.studentLoanPence
                            )
                        }

                        if res.postgradLoanPence > 0 {
                            LedgerRow(
                                label: "Postgraduate Loan",
                                amount: -res.postgradLoanPence
                            )
                        }

                        if res.pensionEeCashPence > 0 {
                            LedgerRow(
                                label: state.pensionScheme == .reliefAtSource ? "Pension (Employee Cash)" : "Pension (Net Pay)",
                                amount: -res.pensionEeCashPence
                            )
                        }

                        Divider()
                            .padding(.vertical, 2)

                        LedgerRow(
                            label: "Net Pay",
                            amount: res.netPayPence,
                            emphasized: true
                        )
                    }

                    if state.pensionScheme == .reliefAtSource && res.pensionReliefPence > 0 {
                        Text("Includes \(MoneyFormat.gbp(res.pensionReliefPence)) basic-rate tax relief added by your pension provider (\(MoneyFormat.gbp(res.pensionEeGrossPence)) gross).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Divider()

                    // Employer Cost
                    VStack(alignment: .leading, spacing: 8) {
                        Text("EMPLOYER COST")
                            .font(.caption)
                            .fontWeight(.medium)
                            .tracking(0.6)
                            .foregroundStyle(.secondary)

                        LedgerRow(label: "Gross Salary", amount: res.grossPayPence)
                        LedgerRow(label: "Employer NI (15%)", amount: res.employerNiPence, muted: res.employerNiPence == 0)

                        if res.pensionErPence > 0 {
                            LedgerRow(label: "Employer Pension", amount: res.pensionErPence)
                        }

                        Divider()
                            .padding(.vertical, 2)

                        LedgerRow(
                            label: "Total Employer Cost",
                            amount: res.totalEmployerCostPence,
                            emphasized: true
                        )
                    }
                } else {
                    ContentUnavailableView(
                        state.needsGrossPayPrompt ? "Enter Gross Pay" : "Check Inputs",
                        systemImage: state.needsGrossPayPrompt ? "sterlingsign.circle" : "exclamationmark.triangle",
                        description: Text(
                            state.needsGrossPayPrompt
                                ? "Enter this period's gross pay for \(state.employee.fullName) to calculate take-home pay."
                                : (state.grossValidationError ?? state.taxCodeError ?? "Enter a valid gross pay and UK tax code.")
                        )
                    )
                    .padding(.top, 40)
                }
            }
            .padding(20)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if state.latestValidResult != nil {
                VStack(spacing: 0) {
                    Divider()
                    HStack(spacing: 10) {
                        Button("Preview Payslip") {
                            state.selectedSection = .payslip
                        }
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)

                        Button("Export PDF…") {
                            state.exportPayslipPdf()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .background(.bar)
            }
        }
    }

    private func payeLabel(_ res: PayslipResult) -> String {
        if res.payeTaxPence < 0 {
            return "Income Tax Refund (PAYE)"
        }
        if res.taxCapped {
            return "Income Tax (50% Cap)"
        }
        return "Income Tax (PAYE)"
    }

    private func takeHomeContextLine(_ res: PayslipResult) -> String? {
        guard res.grossPayPence > 0 else { return nil }
        let pct = (Double(res.netPayPence) / Double(res.grossPayPence)) * 100.0
        let pctStr = String(format: "%.1f%%", pct)
        if res.totalDeductionsPence < 0 {
            return "\(pctStr) take-home · +\(MoneyFormat.gbp(-res.totalDeductionsPence)) net refund"
        }
        return "\(pctStr) take-home · \(MoneyFormat.gbp(res.totalDeductionsPence)) deductions"
    }

    private func opticalHeroAmount(_ pence: Int64) -> Text {
        let neg = pence < 0
        let absVal: UInt64 = pence == Int64.min ? UInt64(Int64.max) + 1 : UInt64(abs(pence))
        let pounds = absVal / 100
        let rem = absVal % 100

        let rawPounds = String(pounds)
        var formattedPounds = ""
        let n = rawPounds.count
        for (idx, ch) in rawPounds.enumerated() {
            if idx > 0 && (n - idx) % 3 == 0 {
                formattedPounds.append(",")
            }
            formattedPounds.append(ch)
        }
        let pencePart = rem < 10 ? ".0\(rem)" : ".\(rem)"

        let prefix = Text("\(neg ? "−" : "")£")
            .font(.system(size: 24, weight: .regular))
            .foregroundStyle(.secondary)
        let whole = Text(formattedPounds)
            .font(.system(size: 38, weight: .semibold))
            .tracking(-1.0)
        let fraction = Text(pencePart)
            .font(.system(size: 24, weight: .medium))
            .foregroundStyle(.secondary)

        return (prefix + whole + fraction)
            .monospacedDigit()
    }
}

private struct LedgerRow: View {
    let label: String
    let amount: Int64
    var muted: Bool = false
    var emphasized: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(emphasized ? .callout.weight(.semibold) : .callout)
                .foregroundStyle(muted ? .tertiary : .primary)
            Spacer(minLength: 12)
            Text(formatted)
                .font(emphasized ? .callout.weight(.semibold) : .callout)
                .monospacedDigit()
                .foregroundStyle(muted ? .tertiary : .primary)
        }
    }

    private var formatted: String {
        if amount < 0 {
            return "−\(MoneyFormat.gbp(-amount))"
        }
        return MoneyFormat.gbp(amount)
    }
}

// MARK: - 2. Employees (Persistent Saved Roster + Read-Only HMRC SQLite Import)

struct EmployeesWorkspaceView: View {
    @ObservedObject var state: PayrollAppState

    private var sortedSavedEmployees: [SavedEmployee] {
        state.filteredSavedRoster.sorted(using: state.savedEmployeeSortOrder)
    }

    private var sortedHmrcEmployees: [ImportedEmployee] {
        state.filteredEmployees.sorted(using: state.employeeSortOrder)
    }

    private var hasDefaultHmrcDb: Bool {
        HmrcImporter.firstExistingDefaultPath() != nil
    }

    private var showSourcePicker: Bool {
        !state.savedRoster.isEmpty && state.snapshot != nil
    }

    private var subtitleText: String {
        switch state.effectiveEmployeeListSource {
        case .savedRoster:
            let count = state.savedRoster.count
            return count == 0
                ? "Persistent Staff Roster & HMRC Read-Only Import"
                : "\(count) saved \(count == 1 ? "employee" : "employees") · \(state.companyProfile.companyName)"
        case .hmrcImport:
            if let snap = state.snapshot {
                return "\(snap.employees.count) imported · \(snap.sourcePath)"
            }
            return "HMRC Basic PAYE Tools Read-Only Import"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if showSourcePicker {
                HStack(spacing: 12) {
                    Picker("Source", selection: $state.employeeListSource) {
                        Text("Saved Roster (\(state.savedRoster.count))").tag(EmployeeListSource.savedRoster)
                        Text("HMRC Import (\(state.snapshot?.employees.count ?? 0))").tag(EmployeeListSource.hmrcImport)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 280)

                    Spacer()

                    if state.effectiveEmployeeListSource == .hmrcImport,
                       let snap = state.snapshot, !snap.employees.isEmpty {
                        Button("Save All to Roster") {
                            state.importCurrentSnapshotToRoster()
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(Color(nsColor: .windowBackgroundColor))

                Divider()
            }

            if state.savedRoster.isEmpty && state.snapshot == nil {
                ContentUnavailableView {
                    Label("No Employees Yet", systemImage: "person.2")
                } description: {
                    Text(state.importErrorMessage ?? "Add staff to your persistent local roster, open an HMRC Basic PAYE Tools sqlite3.db file strictly read-only, or load sample employees.")
                } actions: {
                    HStack(spacing: 10) {
                        Button("Add Employee…") {
                            state.openAddEmployeeSheet()
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Open HMRC sqlite3.db…") {
                            state.openHmrcDatabasePanel()
                        }

                        Button("Load ~/HMRC/ DB") {
                            state.loadDefaultHmrcDatabase()
                        }
                        .help(hasDefaultHmrcDb
                            ? "Load detected HMRC Basic PAYE Tools database from ~/HMRC/ (read-only)"
                            : "Check standard ~/HMRC/ paths for an existing Basic PAYE Tools database")

                        Button("Load Sample Company") {
                            state.loadSampleCompany()
                        }
                    }
                }
            } else if state.effectiveEmployeeListSource == .savedRoster {
                savedRosterContent
            } else if let snapshot = state.snapshot {
                hmrcSnapshotContent(snapshot)
            }
        }
        .sheet(isPresented: $state.showAddEmployeeSheet) {
            AddEmployeeSheet(state: state)
        }
        .inspector(isPresented: $state.showInspector) {
            Group {
                if state.effectiveEmployeeListSource == .savedRoster {
                    if let selected = state.selectedSavedEmployee {
                        SavedEmployeeDetailInspector(employee: selected, state: state)
                    } else {
                        ContentUnavailableView(
                            "No Employee Selected",
                            systemImage: "person.crop.rectangle",
                            description: Text("Select a saved employee to inspect details or double-click a row to run pay.")
                        )
                    }
                } else {
                    if let selected = state.selectedTableEmployee {
                        EmployeeDetailInspector(employee: selected, state: state)
                    } else {
                        ContentUnavailableView(
                            "No Employee Selected",
                            systemImage: "person.crop.rectangle",
                            description: Text("Select an employee to inspect 2026–27 YTD figures or double-click a row to run pay.")
                        )
                    }
                }
            }
            .inspectorColumnWidth(min: 330, ideal: 370, max: 420)
        }
        .navigationTitle("Employees")
        .navigationSubtitle(subtitleText)
        .searchable(text: $state.searchQuery, prompt: "Filter employees")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    state.openAddEmployeeSheet()
                } label: {
                    Label("Add Employee", systemImage: "plus")
                }
                .help("Add a new employee to your persistent staff roster")

                Button(role: .destructive) {
                    if let id = state.selectedSavedEmployeeId {
                        state.deleteSavedEmployee(id: id)
                    }
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .disabled(state.effectiveEmployeeListSource != .savedRoster || state.selectedSavedEmployeeId == nil)
                .help("Delete the selected employee from your saved roster")

                Button {
                    state.exportAllPayslipsPdf()
                } label: {
                    Label("Export All PDFs", systemImage: "square.and.arrow.up.on.square")
                }
                .disabled(!state.canBatchExportPayslips)
                .help("Export branded 2026–27 PDF payslips for all \(state.batchExportCount) employees to a folder")

                Menu {
                    Button {
                        state.loadDefaultHmrcDatabase()
                    } label: {
                        Label("Load ~/HMRC/ DB (Read-Only)", systemImage: "externaldrive")
                    }

                    Button {
                        state.openHmrcDatabasePanel()
                    } label: {
                        Label("Open HMRC sqlite3.db…", systemImage: "folder")
                    }

                    Divider()

                    Button {
                        state.loadSampleCompany()
                    } label: {
                        Label("Load Sample Company", systemImage: "person.3")
                    }
                } label: {
                    Label("Import", systemImage: "externaldrive")
                }
                .help("Open HMRC sqlite3.db strictly read-only or load built-in sample data")

                Button {
                    state.showInspector.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.trailing")
                }
                .help("Toggle Employee Inspector (⌥⌘I)")
            }
        }
    }

    @ViewBuilder
    private var savedRosterContent: some View {
        if sortedSavedEmployees.isEmpty {
            ContentUnavailableView {
                Label("No Matching Employees", systemImage: "person.slash")
            } description: {
                Text("No saved employees match \"\(state.searchQuery)\".")
            } actions: {
                Button("Clear Filter") {
                    state.searchQuery = ""
                }
            }
        } else {
            Table(sortedSavedEmployees, selection: $state.selectedSavedEmployeeId, sortOrder: $state.savedEmployeeSortOrder) {
                TableColumn("Name", value: \.fullName) { emp in
                    Text(emp.fullName)
                        .fontWeight(.medium)
                }

                TableColumn("Payroll ID", value: \.payrollId) { emp in
                    Text(emp.payrollId)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 95)

                TableColumn("Tax Code", value: \.taxCode) { emp in
                    Text(emp.w1m1 ? "\(emp.taxCode) X" : emp.taxCode)
                        .font(.system(.body, design: .monospaced))
                }
                .width(min: 75, ideal: 90)

                TableColumn("NI", value: \.niCategoryLetter) { emp in
                    Text(emp.niCategory.rawValue)
                        .font(.system(.body, design: .monospaced))
                }
                .width(36)

                TableColumn("Gross Pay", value: \.grossPayPence) { emp in
                    Text(MoneyFormat.gbp(emp.grossPayPence))
                        .monospacedDigit()
                }
                .alignment(.trailing)

                TableColumn("YTD Pay", value: \.ytdTaxablePayPence) { emp in
                    Text(MoneyFormat.gbp(emp.ytdTaxablePayPence))
                        .monospacedDigit()
                }
                .alignment(.trailing)

                TableColumn("YTD Tax", value: \.ytdTaxPaidPence) { emp in
                    Text(MoneyFormat.gbp(emp.ytdTaxPaidPence))
                        .monospacedDigit()
                }
                .alignment(.trailing)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .contextMenu(forSelectionType: SavedEmployee.ID.self) { ids in
                if let id = ids.first,
                   let emp = state.savedRoster.first(where: { $0.id == id }) {
                    Button("Run Pay in Calculator") {
                        state.loadSavedEmployeeIntoCalculator(emp, navigateTo: .calculator)
                    }
                    Button("Preview Payslip") {
                        state.loadSavedEmployeeIntoCalculator(emp, navigateTo: .payslip)
                    }
                    Divider()
                    Button("Delete from Roster", role: .destructive) {
                        state.deleteSavedEmployee(id: emp.id)
                    }
                }
            } primaryAction: { ids in
                if let id = ids.first,
                   let emp = state.savedRoster.first(where: { $0.id == id }) {
                    state.loadSavedEmployeeIntoCalculator(emp, navigateTo: .calculator)
                }
            }
        }
    }

    @ViewBuilder
    private func hmrcSnapshotContent(_ snapshot: PayrollSnapshot) -> some View {
        VStack(spacing: 0) {
            if let emp = snapshot.employers.first {
                HStack(spacing: 16) {
                    Text(emp.name)
                        .font(.headline)
                    if !emp.payeRef.isEmpty {
                        Text("PAYE \(emp.payeRef)")
                            .font(.system(.subheadline, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    if !emp.accountsOfficeRef.isEmpty {
                        Text("AO \(emp.accountsOfficeRef)")
                            .font(.system(.subheadline, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !showSourcePicker && !snapshot.employees.isEmpty {
                        Button("Save All to Roster") {
                            state.importCurrentSnapshotToRoster()
                        }
                        .controlSize(.small)
                    }
                    Text("Read-only")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(nsColor: .windowBackgroundColor))

                Divider()
            }

            if sortedHmrcEmployees.isEmpty {
                ContentUnavailableView {
                    Label("No Employees", systemImage: "person.slash")
                } description: {
                    Text(snapshot.employees.isEmpty
                        ? "This HMRC database has 0 employee records for 2026–27."
                        : "No employees match \"\(state.searchQuery)\".")
                } actions: {
                    if snapshot.employees.isEmpty {
                        HStack(spacing: 10) {
                            Button("Add Employee…") {
                                state.showAddEmployeeSheet = true
                            }
                            .buttonStyle(.borderedProminent)

                            Button("Open Another DB…") {
                                state.openHmrcDatabasePanel()
                            }

                            Button("Load Sample Company") {
                                state.loadSampleCompany()
                            }
                        }
                    } else {
                        Button("Clear Filter") {
                            state.searchQuery = ""
                        }
                    }
                }
            } else {
                Table(sortedHmrcEmployees, selection: $state.selectedEmployeeTableId, sortOrder: $state.employeeSortOrder) {
                    TableColumn("Name", value: \.fullName) { emp in
                        Text(emp.fullName)
                            .fontWeight(.medium)
                    }

                    TableColumn("Payroll ID", value: \.payrollId) { emp in
                        Text(emp.payrollId)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 80, ideal: 95)

                    TableColumn("Tax Code", value: \.taxCode) { emp in
                        Text(emp.w1m1 ? "\(emp.taxCode) X" : emp.taxCode)
                            .font(.system(.body, design: .monospaced))
                    }
                    .width(min: 75, ideal: 90)

                    TableColumn("NI", value: \.niLetter) { emp in
                        Text(emp.niLetter)
                            .font(.system(.body, design: .monospaced))
                    }
                    .width(36)

                    TableColumn("YTD Pay", value: \.ytdPayPence) { emp in
                        Text(MoneyFormat.gbp(emp.ytdPayPence))
                            .monospacedDigit()
                    }
                    .alignment(.trailing)

                    TableColumn("YTD Tax", value: \.ytdTaxPence) { emp in
                        Text(MoneyFormat.gbp(emp.ytdTaxPence))
                            .monospacedDigit()
                    }
                    .alignment(.trailing)

                    TableColumn("YTD EE NI", value: \.ytdEeNiPence) { emp in
                        Text(MoneyFormat.gbp(emp.ytdEeNiPence))
                            .monospacedDigit()
                    }
                    .alignment(.trailing)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .contextMenu(forSelectionType: ImportedEmployee.ID.self) { ids in
                    if let id = ids.first,
                       let emp = snapshot.employees.first(where: { $0.id == id }) {
                        Button("Run Pay in Calculator") {
                            state.loadEmployeeIntoCalculator(emp, navigateTo: .calculator)
                        }
                        Button("Preview Payslip") {
                            state.loadEmployeeIntoCalculator(emp, navigateTo: .payslip)
                        }
                        Divider()
                        Button("Save to Roster") {
                            state.addSavedEmployee(SavedEmployee.fromImported(emp))
                        }
                    }
                } primaryAction: { ids in
                    if let id = ids.first,
                       let emp = snapshot.employees.first(where: { $0.id == id }) {
                        state.loadEmployeeIntoCalculator(emp, navigateTo: .calculator)
                    }
                }
            }
        }
    }
}

private struct SavedEmployeeDetailInspector: View {
    let employee: SavedEmployee
    @ObservedObject var state: PayrollAppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(employee.fullName)
                        .font(.title3.weight(.semibold))
                    Text("\(employee.payrollId) · NINO \(employee.nino.isEmpty ? "—" : employee.nino)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Divider()

                VStack(spacing: 8) {
                    DetailLine(label: "Gross Pay", value: "\(MoneyFormat.gbp(employee.grossPayPence)) / \(employee.frequency == .monthly ? "mo" : "wk")", mono: false)
                    DetailLine(label: "Tax Code", value: employee.taxCode + (employee.w1m1 ? " (W1/M1)" : ""), mono: true)
                    DetailLine(label: "NI Category", value: employee.niCategory.rawValue, mono: true)
                    DetailLine(label: "Director", value: employee.directorAnnual ? "Yes (Annual)" : "No", mono: false)
                    DetailLine(label: "Student Loan", value: employee.studentLoan.label, mono: false)
                    DetailLine(label: "Pension", value: employee.pensionScheme == .none ? "None" : "\(employee.pensionScheme.rawValue) (\(employee.pensionEeBps / 100)% / \(employee.pensionErBps / 100)%)", mono: false)
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("2026–27 YEAR TO DATE")
                        .font(.caption)
                        .fontWeight(.medium)
                        .tracking(0.6)
                        .foregroundStyle(.secondary)

                    LedgerRow(label: "Taxable Pay", amount: employee.ytdTaxablePayPence)
                    LedgerRow(label: "Income Tax", amount: employee.ytdTaxPaidPence)
                    LedgerRow(label: "Employee NI", amount: employee.ytdEeNiPence)
                    LedgerRow(label: "Employer NI", amount: employee.ytdErNiPence)
                }
            }
            .padding(20)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                VStack(spacing: 8) {
                    Button("Run Pay in Calculator") {
                        state.loadSavedEmployeeIntoCalculator(employee, navigateTo: .calculator)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)

                    HStack(spacing: 8) {
                        Button("Preview Payslip") {
                            state.loadSavedEmployeeIntoCalculator(employee, navigateTo: .payslip)
                        }
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)

                        Button("Delete", role: .destructive) {
                            state.deleteSavedEmployee(id: employee.id)
                        }
                        .controlSize(.large)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(.bar)
        }
    }
}

private struct AddEmployeeSheet: View {
    @ObservedObject var state: PayrollAppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Employee") {
                    TextField("Full Name", text: $state.addEmployeeDraft.fullName, prompt: Text("e.g. Alex Carter"))
                        .textFieldStyle(.roundedBorder)
                    TextField("Payroll ID", text: $state.addEmployeeDraft.payrollId, prompt: Text("EMP001"))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                    TextField("NI Number (Optional)", text: $state.addEmployeeDraft.nino, prompt: Text("QQ123456C"))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                }

                Section("Pay & Tax Setup (2026–27)") {
                    LabeledContent("Gross Pay") {
                        HStack(spacing: 4) {
                            Text("£")
                                .foregroundStyle(.secondary)
                            TextField("3500.00", text: $state.addEmployeeDraft.grossPayText)
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .frame(width: 112)
                        }
                    }

                    Picker("Pay Frequency", selection: $state.addEmployeeDraft.frequency) {
                        ForEach(PayFrequency.allCases) { freq in
                            Text(freq.label).tag(freq)
                        }
                    }
                    .pickerStyle(.segmented)

                    LabeledContent("Tax Code") {
                        TextField("1257L", text: $state.addEmployeeDraft.taxCode)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 96)
                    }

                    Toggle("Week 1 / Month 1 (Non-Cumulative)", isOn: $state.addEmployeeDraft.w1m1)

                    Picker("NI Category", selection: $state.addEmployeeDraft.niCategory) {
                        ForEach(NiCategory.allCases) { cat in
                            Text(cat.displayTitle).tag(cat)
                        }
                    }

                    Toggle("Director (Annual NI Method)", isOn: $state.addEmployeeDraft.directorAnnual)
                }

                Section("Loans & Pension") {
                    Picker("Student Loan", selection: $state.addEmployeeDraft.studentLoan) {
                        ForEach(StudentLoanPlan.allCases) { plan in
                            Text(plan.label).tag(plan)
                        }
                    }

                    Toggle("Postgraduate Loan (6%)", isOn: $state.addEmployeeDraft.postgradLoan)

                    Picker("Workplace Pension", selection: $state.addEmployeeDraft.pensionScheme) {
                        ForEach(PensionScheme.allCases) { scheme in
                            Text(scheme.rawValue).tag(scheme)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Add to Roster") {
                    let draft = state.addEmployeeDraft
                    let trimmedPid = draft.payrollId.trimmingCharacters(in: .whitespacesAndNewlines)
                    let record = SavedEmployee(
                        fullName: draft.fullName.trimmingCharacters(in: .whitespacesAndNewlines),
                        payrollId: trimmedPid.isEmpty ? state.nextPayrollId() : trimmedPid,
                        nino: draft.nino.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                        taxCode: draft.taxCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                        w1m1: draft.w1m1,
                        niCategory: draft.niCategory,
                        directorAnnual: draft.directorAnnual,
                        studentLoan: draft.studentLoan,
                        postgradLoan: draft.postgradLoan,
                        frequency: draft.frequency,
                        grossPayPence: draft.parsedGrossPence ?? 0,
                        pensionScheme: draft.pensionScheme,
                        pensionBasis: .qualifyingEarnings,
                        pensionEeBps: draft.pensionScheme == .none ? 0 : 500,
                        pensionErBps: draft.pensionScheme == .none ? 0 : 300
                    )
                    state.addSavedEmployee(record)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!state.addEmployeeDraft.canSave)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.bar)
        }
        .frame(width: 460, height: 540)
    }
}

private struct EmployeeDetailInspector: View {
    let employee: ImportedEmployee
    @ObservedObject var state: PayrollAppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(employee.fullName)
                        .font(.title3.weight(.semibold))
                    Text("\(employee.payrollId) · NINO \(employee.nino.isEmpty ? "—" : employee.nino)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Divider()

                VStack(spacing: 8) {
                    DetailLine(label: "Tax Code", value: employee.taxCode + (employee.w1m1 ? " (W1/M1)" : ""), mono: true)
                    DetailLine(label: "NI Category", value: employee.niLetter, mono: true)
                    DetailLine(label: "Director", value: employee.isDirector ? "Yes (\(employee.nicMethod))" : "No", mono: false)
                    DetailLine(label: "Student Loan", value: StudentLoanPlan.parse(employee.studentLoanPlan).label, mono: false)
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("2026–27 YEAR TO DATE")
                        .font(.caption)
                        .fontWeight(.medium)
                        .tracking(0.6)
                        .foregroundStyle(.secondary)

                    LedgerRow(label: "Taxable Pay", amount: employee.ytdPayPence)
                    LedgerRow(label: "Income Tax", amount: employee.ytdTaxPence)
                    LedgerRow(label: "Employee NI", amount: employee.ytdEeNiPence)
                    LedgerRow(label: "Employer NI", amount: employee.ytdErNiPence)
                }
            }
            .padding(20)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                VStack(spacing: 8) {
                    Button("Run Pay in Calculator") {
                        state.loadEmployeeIntoCalculator(employee, navigateTo: .calculator)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)

                    Button("Preview Payslip") {
                        state.loadEmployeeIntoCalculator(employee, navigateTo: .payslip)
                    }
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(.bar)
        }
    }
}

private struct DetailLine: View {
    let label: String
    let value: String
    var mono: Bool = false

    var body: some View {
        HStack {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            if mono {
                Text(value)
                    .font(.system(.callout, design: .monospaced))
            } else {
                Text(value)
                    .font(.callout)
            }
        }
    }
}

// MARK: - 3. Payslip Preview & PDF (Bespoke British Print Sheet on Desk Surface)

struct PayslipWorkspaceView: View {
    @ObservedObject var state: PayrollAppState

    var body: some View {
        Group {
            if let result = state.latestValidResult {
                GeometryReader { geo in
                    let scale: CGFloat = state.payslipFitToWidth
                        ? min(1.0, max(0.45, (geo.size.width - 64) / 595.0))
                        : 1.0
                    let scaledW = 595.0 * scale
                    let scaledH = 842.0 * scale

                    ScrollView([.horizontal, .vertical]) {
                        PayslipPaperView(
                            employer: state.employer,
                            companyProfile: state.companyProfile,
                            logoImage: state.companyLogoImage,
                            employee: state.employee,
                            input: state.currentPayslipInput,
                            result: result,
                            ytdPayPence: state.ytdTaxablePayPence + result.taxablePayPence,
                            ytdTaxPence: state.ytdTaxPaidPence + result.payeTaxPence,
                            ytdEeNiPence: state.ytdEeNiPence + result.employeeNiPence
                        )
                        .frame(width: 595, height: 842)
                        .environment(\.colorScheme, .light)
                        .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
                        )
                        .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
                        .shadow(color: .black.opacity(0.10), radius: 20, y: 8)
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(width: scaledW, height: scaledH, alignment: .topLeading)
                        .padding(32)
                        .frame(minWidth: geo.size.width)
                    }
                    .background(Color(nsColor: .underPageBackgroundColor))
                }
            } else {
                ContentUnavailableView(
                    "Payslip Unavailable",
                    systemImage: "doc.text",
                    description: Text("Fix the Gross Pay or Tax Code in Calculator to preview and export a payslip.")
                )
            }
        }
        .navigationTitle("Payslip")
        .navigationSubtitle("\(state.employee.fullName) · \(state.frequency.periodUnitName) \(state.periodNumber)")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                EmployeeSwitcherMenu(state: state, destination: .payslip)

                Picker("Zoom", selection: $state.payslipFitToWidth) {
                    Text("Fit").tag(true)
                    Text("100%").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(width: 102)
                .help("Fit A4 payslip to window width or inspect at 100% print scale")

                Button {
                    state.printPayslip()
                } label: {
                    Label("Print", systemImage: "printer")
                }
                .disabled(state.latestValidResult == nil)
                .help("Print Payslip (⌘P)")

                Button {
                    state.exportPayslipPdf()
                } label: {
                    Label("Export PDF", systemImage: "square.and.arrow.up")
                }
                .disabled(state.latestValidResult == nil)
                .help("Export Payslip PDF (⇧⌘E)")
            }
        }
    }
}

struct PayslipPaperView: View {
    let employer: FpsEmployerInfo
    let companyProfile: CompanyProfile
    let logoImage: NSImage?
    let employee: FpsEmployeeInfo
    let input: PayslipInput
    let result: PayslipResult
    let ytdPayPence: Int64
    let ytdTaxPence: Int64
    let ytdEeNiPence: Int64

    private var accentColor: Color {
        companyProfile.accentColor
    }

    private var displayAddress: String {
        let profileAddr = companyProfile.formattedAddress
        if !profileAddr.isEmpty { return profileAddr }
        return employer.addressLine.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private let netBandTint = Color(red: 0.969, green: 0.973, blue: 0.980) // #F7F8FA
    private let subtleRule = Color(white: 0.90)
    private let dividerRule = Color(white: 0.84)

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Top 2.5pt branded stationery rule
            Rectangle()
                .fill(accentColor)
                .frame(height: 2.5)

            // Masthead (Optional Company Logo + Company Name/Address + Payslip Period)
            HStack(alignment: .top, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    if let logoImage {
                        Image(nsImage: logoImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 112, maxHeight: 38, alignment: .leading)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(employer.employerName)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.black)
                        if !displayAddress.isEmpty {
                            Text(displayAddress)
                                .font(.system(size: 9.5))
                                .foregroundStyle(Color(white: 0.42))
                                .lineLimit(2)
                        }
                        Text("PAYE Ref \(employer.taxOfficeNumber)/\(employer.taxOfficeReference)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Color(white: 0.38))
                    }
                }

                Spacer(minLength: 12)

                VStack(alignment: .trailing, spacing: 3) {
                    Text("PAYSLIP")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.6)
                        .foregroundStyle(accentColor)
                    Text("Tax Year 2026–27 · \(input.frequency == .monthly ? "Month" : "Week") \(input.periodNumber)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.black)
                    Text("Pay Date \(employee.paymentDate)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color(white: 0.38))
                }
            }

            Rectangle()
                .fill(Color.black)
                .frame(height: 1)

            // Equal-width Grid for Employee Metadata
            Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 4) {
                GridRow {
                    PaperMeta(label: "EMPLOYEE", value: employee.fullName)
                    PaperMeta(label: "PAYROLL ID", value: employee.payrollId, mono: true)
                    PaperMeta(label: "NI NUMBER", value: employee.nino, mono: true)
                    PaperMeta(label: "TAX CODE", value: input.taxCode + (input.w1m1 ? " W1/M1" : ""), mono: true)
                    PaperMeta(label: "NI CAT", value: input.niCategory.rawValue, mono: true)
                }
            }

            // Two-column Payments & Deductions with vertical divider and crisp rules
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    // Payments Column
                    VStack(alignment: .leading, spacing: 0) {
                        Text("PAYMENTS")
                            .font(.system(size: 9.5, weight: .semibold))
                            .tracking(1.1)
                            .foregroundStyle(Color(white: 0.36))
                            .padding(.bottom, 6)

                        Rectangle().fill(Color.black).frame(height: 1)

                        PaperRow(label: "Basic Pay", amount: result.grossPayPence)
                            .padding(.vertical, 8)
                        Rectangle().fill(subtleRule).frame(height: 0.5)

                        Spacer(minLength: 36)
                    }
                    .padding(.trailing, 18)
                    .frame(maxWidth: .infinity, alignment: .topLeading)

                    Rectangle()
                        .fill(dividerRule)
                        .frame(width: 0.5)

                    // Deductions Column
                    VStack(alignment: .leading, spacing: 0) {
                        Text("DEDUCTIONS")
                            .font(.system(size: 9.5, weight: .semibold))
                            .tracking(1.1)
                            .foregroundStyle(Color(white: 0.36))
                            .padding(.bottom, 6)

                        Rectangle().fill(Color.black).frame(height: 1)

                        PaperRow(
                            label: result.payeTaxPence < 0 ? "Income Tax Refund (PAYE)" : "Income Tax (PAYE)",
                            amount: result.payeTaxPence
                        )
                        .padding(.vertical, 8)
                        Rectangle().fill(subtleRule).frame(height: 0.5)

                        PaperRow(label: "National Insurance", amount: result.employeeNiPence)
                            .padding(.vertical, 8)
                        Rectangle().fill(subtleRule).frame(height: 0.5)

                        if result.studentLoanPence > 0 {
                            PaperRow(label: "Student Loan (\(input.studentLoan.label))", amount: result.studentLoanPence)
                                .padding(.vertical, 8)
                            Rectangle().fill(subtleRule).frame(height: 0.5)
                        }
                        if result.postgradLoanPence > 0 {
                            PaperRow(label: "Postgraduate Loan", amount: result.postgradLoanPence)
                                .padding(.vertical, 8)
                            Rectangle().fill(subtleRule).frame(height: 0.5)
                        }
                        if result.pensionEeCashPence > 0 {
                            PaperRow(label: "Workplace Pension", amount: result.pensionEeCashPence)
                                .padding(.vertical, 8)
                            Rectangle().fill(subtleRule).frame(height: 0.5)
                        }

                        Spacer(minLength: 16)
                    }
                    .padding(.leading, 18)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(minHeight: 196)

                // Aligned Column Totals Strip
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        Rectangle().fill(Color.black).frame(height: 0.75)
                        PaperRow(label: "Total Gross Pay", amount: result.grossPayPence, bold: true)
                            .padding(.vertical, 8)
                    }
                    .padding(.trailing, 18)
                    .frame(maxWidth: .infinity)

                    Rectangle()
                        .fill(dividerRule)
                        .frame(width: 0.5)

                    VStack(spacing: 0) {
                        Rectangle().fill(Color.black).frame(height: 0.75)
                        PaperRow(label: "Total Deductions", amount: result.totalDeductionsPence, bold: true)
                            .padding(.vertical, 8)
                    }
                    .padding(.leading, 18)
                    .frame(maxWidth: .infinity)
                }
            }

            // Double-rule Net Pay Summary Band
            VStack(spacing: 0) {
                Rectangle().fill(Color.black).frame(height: 1.5)
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("NET PAY")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(1.4)
                            .foregroundStyle(accentColor)
                        Text(companyProfile.effectivePaymentMethodLabel)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color(white: 0.42))
                    }
                    Spacer()
                    Text(MoneyFormat.gbp(result.netPayPence))
                        .font(.system(size: 26, weight: .semibold))
                        .monospacedDigit()
                        .tracking(-0.5)
                        .foregroundStyle(.black)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(netBandTint)
                Rectangle().fill(Color.black).frame(height: 1.5)
            }

            // Year to Date & Employer Contributions
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("YEAR TO DATE (2026–27)")
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(1.1)
                        .foregroundStyle(Color(white: 0.36))
                        .padding(.bottom, 6)
                    Rectangle().fill(Color.black).frame(height: 1)

                    PaperRow(label: "Taxable Pay YTD", amount: ytdPayPence)
                        .padding(.vertical, 7)
                    Rectangle().fill(subtleRule).frame(height: 0.5)

                    PaperRow(label: "Income Tax YTD", amount: ytdTaxPence)
                        .padding(.vertical, 7)
                    Rectangle().fill(subtleRule).frame(height: 0.5)

                    PaperRow(label: "Employee NI YTD", amount: ytdEeNiPence)
                        .padding(.vertical, 7)
                }
                .padding(.trailing, 18)
                .frame(maxWidth: .infinity)

                Rectangle()
                    .fill(dividerRule)
                    .frame(width: 0.5)

                VStack(alignment: .leading, spacing: 0) {
                    Text("EMPLOYER CONTRIBUTIONS")
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(1.1)
                        .foregroundStyle(Color(white: 0.36))
                        .padding(.bottom, 6)
                    Rectangle().fill(Color.black).frame(height: 1)

                    PaperRow(label: "Employer NI", amount: result.employerNiPence)
                        .padding(.vertical, 7)
                    Rectangle().fill(subtleRule).frame(height: 0.5)

                    PaperRow(label: "Employer Pension", amount: result.pensionErPence)
                        .padding(.vertical, 7)
                    Rectangle().fill(subtleRule).frame(height: 0.5)

                    PaperRow(label: "Total Employer Cost", amount: result.totalEmployerCostPence, bold: true)
                        .padding(.vertical, 7)
                }
                .padding(.leading, 18)
                .frame(maxWidth: .infinity)
            }

            Spacer()

            // Quiet British Colophon
            VStack(alignment: .leading, spacing: 6) {
                if let footerNote = companyProfile.effectiveFooterNote {
                    Text(footerNote)
                        .font(.system(size: 8.5))
                        .foregroundStyle(Color(white: 0.44))
                        .lineLimit(2)
                }
                Rectangle().fill(subtleRule).frame(height: 0.5)
                HStack {
                    Text("Strictly Private & Confidential")
                        .font(.system(size: 8.5, weight: .medium))
                        .tracking(0.5)
                        .foregroundStyle(Color(white: 0.48))
                    Spacer()
                    Text("Basic PAYE Native · 2026–27 UK Statutory PAYE & NI Rates")
                        .font(.system(size: 8.5))
                        .foregroundStyle(Color(white: 0.55))
                }
            }
        }
        .padding(48)
        .background(Color.white)
    }
}

private struct PaperMeta: View {
    let label: String
    let value: String
    var mono: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(Color(white: 0.46))
            Text(value.isEmpty ? "—" : value)
                .font(mono ? .system(size: 10.5, design: .monospaced) : .system(size: 10.5, weight: .medium))
                .foregroundStyle(.black)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PaperRow: View {
    let label: String
    let amount: Int64
    var bold: Bool = false

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 10.5, weight: bold ? .semibold : .regular))
                .foregroundStyle(.black)
            Spacer(minLength: 8)
            Text(MoneyFormat.gbp(amount))
                .font(.system(size: 10.5, weight: bold ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(.black)
        }
    }
}

// MARK: - 4. RTI FPS XML View (Syntax-Tinted Editor + Line Gutter + Status Strip)

/// Memoises the tokenised/attributed XML (plus gutter numbers and well-formedness) by `(xml, colorScheme)`.
/// Scrolling, hovering, selection and unrelated state changes re-evaluate `body` but never re-tokenise.
@MainActor
final class XmlRenderCache {
    struct Rendered {
        let lineNumbers: String
        let highlighted: AttributedString
        let isWellFormed: Bool
    }

    private var cachedXml: String?
    private var cachedScheme: ColorScheme?
    private var cached: Rendered?

    func render(_ xml: String, colorScheme: ColorScheme) -> Rendered {
        if let cached, cachedScheme == colorScheme, cachedXml == xml { return cached }

        var lines = 1
        for b in xml.utf8 where b == 10 { lines += 1 }
        if xml.utf8.last == 10 { lines -= 1 }
        lines = max(1, lines)
        var numbers = ""
        numbers.reserveCapacity(lines * 4)
        for n in 1...lines {
            if n > 1 { numbers.append("\n") }
            numbers.append(String(n))
        }

        let rendered = Rendered(
            lineNumbers: numbers,
            highlighted: XmlSyntaxHighlighter.highlight(xml, colorScheme: colorScheme),
            isWellFormed: RtiXmlGenerator.validateWellFormed(xml)
        )
        cachedXml = xml
        cachedScheme = colorScheme
        cached = rendered
        return rendered
    }
}

struct RtiXmlWorkspaceView: View {
    @ObservedObject var state: PayrollAppState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Only this tab ever builds the XML: `RootContentView` instantiates this view solely when
        // `selectedSection == .rtiXml`, and the result is cached by input signature.
        let rendered = state.xmlRenderCache.render(state.generatedFpsXml, colorScheme: colorScheme)
        let lineNumbers = rendered.lineNumbers
        let highlighted = rendered.highlighted
        let isWellFormed = rendered.isWellFormed

        ScrollView([.vertical, .horizontal]) {
            HStack(alignment: .top, spacing: 0) {
                Text(lineNumbers)
                    .font(.system(size: 12, design: .monospaced))
                    .monospacedDigit()
                    .lineSpacing(4)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 18)
                    .padding(.leading, 14)
                    .padding(.trailing, 12)
                    .fixedSize(horizontal: true, vertical: true)

                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(width: 0.5)

                Text(highlighted)
                    .font(.system(size: 12, design: .monospaced))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .padding(.vertical, 18)
                    .padding(.horizontal, 16)
                    .fixedSize(horizontal: true, vertical: true)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 12) {
                    Text(
                        isWellFormed
                            ? "GovTalk 2.0 · Well-formed XML · Preview only (not submitted to HMRC)"
                            : "GovTalk 2.0 · Incomplete XML · Check Calculator inputs"
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                    Spacer()

                    Text("Vendor ID 0000 (placeholder)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .help("Vendor ID 0000 is a test placeholder awaiting official HMRC software recognition.")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .background(.bar)
        }
        .navigationTitle("RTI FPS XML")
        .navigationSubtitle("Preview only · Not submitted to HMRC")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    state.copyFpsXmlToPasteboard()
                } label: {
                    Label(
                        state.xmlCopiedRecently ? "Copied" : "Copy XML",
                        systemImage: state.xmlCopiedRecently ? "checkmark" : "doc.on.doc"
                    )
                    .contentTransition(.symbolEffect(.replace))
                }
                .help("Copy RTI FPS XML preview to clipboard")

                Button {
                    state.exportFpsXmlToFile()
                } label: {
                    Label("Export XML", systemImage: "square.and.arrow.up")
                }
                .help("Save RTI FPS XML preview to a file")
            }
        }
    }
}

enum XmlSyntaxHighlighter {
    /// Pre-built attribute containers (colour/font objects are created once per colour scheme, never per token).
    private struct Palette: @unchecked Sendable {
        let punct: AttributeContainer
        let tag: AttributeContainer
        let attr: AttributeContainer
        let string: AttributeContainer
        let comment: AttributeContainer
        let primary: AttributeContainer
        let primaryMedium: AttributeContainer

        init(dark: Bool) {
            func fg(_ color: Color) -> AttributeContainer {
                var c = AttributeContainer()
                c.foregroundColor = color
                return c
            }
            let tagColor: Color = dark ? Color(red: 0.56, green: 0.67, blue: 0.98) : Color(red: 0.16, green: 0.27, blue: 0.64)
            let attrColor: Color = dark ? Color(red: 0.42, green: 0.80, blue: 0.78) : Color(red: 0.07, green: 0.46, blue: 0.48)
            let stringColor: Color = dark ? Color(red: 0.92, green: 0.66, blue: 0.44) : Color(red: 0.68, green: 0.34, blue: 0.08)
            let commentColor: Color = dark ? Color(white: 0.56) : Color(white: 0.48)

            punct = fg(.secondary)
            tag = fg(tagColor)
            attr = fg(attrColor)
            string = fg(stringColor)
            var cm = fg(commentColor)
            cm.font = .system(size: 12, design: .monospaced).italic()
            comment = cm
            primary = fg(.primary)
            var pm = fg(.primary)
            pm.font = .system(size: 12, weight: .medium, design: .monospaced)
            primaryMedium = pm
        }
    }

    private static let darkPalette = Palette(dark: true)
    private static let lightPalette = Palette(dark: false)

    @inline(__always)
    private static func isWS(_ b: UInt8) -> Bool { b == 32 || (b >= 9 && b <= 13) }

    private enum Style: UInt8 {
        case punct, tag, attr, string, comment, primary, primaryMedium
    }

    private struct Span {
        var scalars: Int
        var style: Style
    }

    static func highlight(_ xml: String, colorScheme: ColorScheme) -> AttributedString {
        let palette = colorScheme == .dark ? darkPalette : lightPalette
        var source = xml
        let spans: [Span] = source.withUTF8 { buf in tokenize(buf) }

        // One bulk string -> AttributedString, then a single attribute write per merged span.
        var result = AttributedString(xml)
        var idx = result.startIndex
        let scalars = result.unicodeScalars
        for span in spans {
            let next = scalars.index(idx, offsetBy: span.scalars)
            let range = idx..<next
            switch span.style {
            case .punct: result[range].mergeAttributes(palette.punct)
            case .tag: result[range].mergeAttributes(palette.tag)
            case .attr: result[range].mergeAttributes(palette.attr)
            case .string: result[range].mergeAttributes(palette.string)
            case .comment: result[range].mergeAttributes(palette.comment)
            case .primary: result[range].mergeAttributes(palette.primary)
            case .primaryMedium: result[range].mergeAttributes(palette.primaryMedium)
            }
            idx = next
        }
        return result
    }

    /// Tokenises UTF-8 XML into style spans (counted in Unicode scalars). Adjacent spans with the same style are merged,
    /// and whitespace-only runs adopt the previous span's style (invisible glyphs, so the rendering is identical but
    /// the attributed string has ~40% fewer runs).
    private static func tokenize(_ buf: UnsafeBufferPointer<UInt8>) -> [Span] {
        var spans: [Span] = []
        spans.reserveCapacity(buf.count / 12 + 8)
        let n = buf.count
        var i = 0

        @inline(__always)
        func scalarCount(_ a: Int, _ b: Int) -> Int {
            var c = 0
            var k = a
            while k < b {
                if buf[k] & 0xC0 != 0x80 { c += 1 }
                k += 1
            }
            return c
        }

        @inline(__always)
        func push(_ a: Int, _ b: Int, _ style: Style) {
            guard b > a else { return }
            let c = scalarCount(a, b)
            if let last = spans.last, last.style == style {
                spans[spans.count - 1].scalars += c
            } else {
                spans.append(Span(scalars: c, style: style))
            }
        }

        @inline(__always)
        func pushWhitespace(_ a: Int, _ b: Int) {
            push(a, b, spans.last?.style ?? .punct)
        }

        while i < n {
            if buf[i] == 60 { // <
                // Comment <!-- ... -->
                if i + 3 < n && buf[i + 1] == 33 && buf[i + 2] == 45 && buf[i + 3] == 45 {
                    let start = i
                    i += 4
                    while i + 2 < n && !(buf[i] == 45 && buf[i + 1] == 45 && buf[i + 2] == 62) { i += 1 }
                    i = min(n, i + 3)
                    push(start, i, .comment)
                    continue
                }

                // Processing instruction <? ... ?>
                if i + 1 < n && buf[i + 1] == 63 {
                    let start = i
                    i += 2
                    while i + 1 < n && !(buf[i] == 63 && buf[i + 1] == 62) { i += 1 }
                    i = min(n, i + 2)
                    push(start, i, .punct)
                    continue
                }

                // Opening or closing tag
                if i + 1 < n && buf[i + 1] == 47 {
                    push(i, i + 2, .punct)
                    i += 2
                } else {
                    push(i, i + 1, .punct)
                    i += 1
                }

                // Tag name
                let nameStart = i
                while i < n && !isWS(buf[i]) && buf[i] != 62 && buf[i] != 47 { i += 1 }
                push(nameStart, i, .tag)

                // Attributes until '>'
                while i < n && buf[i] != 62 {
                    let b = buf[i]
                    if b == 47 && i + 1 < n && buf[i + 1] == 62 {
                        push(i, i + 2, .punct)
                        i += 2
                        break
                    }
                    if isWS(b) {
                        let wsStart = i
                        while i < n && isWS(buf[i]) { i += 1 }
                        pushWhitespace(wsStart, i)
                        continue
                    }
                    if b == 61 {
                        push(i, i + 1, .punct)
                        i += 1
                        continue
                    }
                    if b == 34 || b == 39 {
                        let qStart = i
                        i += 1
                        while i < n && buf[i] != b { i += 1 }
                        if i < n { i += 1 }
                        push(qStart, i, .string)
                        continue
                    }
                    let attrStart = i
                    while i < n && !isWS(buf[i]) && buf[i] != 61 && buf[i] != 62 && buf[i] != 47 { i += 1 }
                    if i == attrStart { i += 1 } // stray "/" inside a tag: consume it so tokenising always advances
                    push(attrStart, i, .attr)
                }

                if i < n && buf[i] == 62 {
                    push(i, i + 1, .punct)
                    i += 1
                }
            } else {
                // Element text payload
                let textStart = i
                while i < n && buf[i] != 60 { i += 1 }
                if isWhitespaceOnly(buf, textStart, i) {
                    pushWhitespace(textStart, i)
                } else if isNumericPayload(buf, textStart, i) {
                    push(textStart, i, .primaryMedium)
                } else {
                    push(textStart, i, .primary)
                }
            }
        }

        return spans
    }

    private static func isWhitespaceOnly(_ buf: UnsafeBufferPointer<UInt8>, _ from: Int, _ to: Int) -> Bool {
        var k = from
        while k < to {
            if !isWS(buf[k]) { return false }
            k += 1
        }
        return true
    }

    private static func isNumericPayload(_ buf: UnsafeBufferPointer<UInt8>, _ from: Int, _ to: Int) -> Bool {
        var lo = from
        var hi = to
        for k in from..<to where buf[k] >= 0x80 {
            // Non-ASCII payloads (rare): fall back to full Unicode whitespace semantics.
            let raw = String(decoding: UnsafeBufferPointer(rebasing: buf[from..<to]), as: UTF8.self)
            return isNumericPayloadUnicode(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        while lo < hi && isWS(buf[lo]) { lo += 1 }
        while hi > lo && isWS(buf[hi - 1]) { hi -= 1 }
        guard lo < hi else { return false }
        var hasDigit = false
        var k = lo
        while k < hi {
            let b = buf[k]
            if b >= 48 && b <= 57 {
                hasDigit = true
            } else if b == 46 || (b == 45 && k == lo) {
                // allowed
            } else {
                return false
            }
            k += 1
        }
        return hasDigit
    }

    private static func isNumericPayloadUnicode(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        var hasDigit = false
        for (idx, ch) in s.enumerated() {
            if ch.isASCII && ch.isNumber {
                hasDigit = true
            } else if ch == "." || (ch == "-" && idx == 0) {
                continue
            } else {
                return false
            }
        }
        return hasDigit
    }
}

// MARK: - 5. Company & Payslip Branding View (Sidebar Cmd+5 & macOS Settings Cmd+,)

struct CompanyBrandingView: View {
    @ObservedObject var state: PayrollAppState
    let isSettingsWindow: Bool

    private var customAccentColorBinding: Binding<Color> {
        Binding(
            get: { state.companyProfile.accentColor },
            set: { newColor in
                state.companyProfile.accentHex = AccentHexColor.hexString(from: newColor)
            }
        )
    }

    private var hasLogo: Bool {
        state.companyLogoImage != nil || state.companyProfile.logoFilename != nil
    }

    var body: some View {
        if isSettingsWindow {
            HStack(spacing: 0) {
                brandingForm
                    .frame(minWidth: 420, maxWidth: .infinity)
                Divider()
                CompanyPayslipMiniPreview(state: state, showOpenPayslipFooter: false)
                    .frame(width: 340)
            }
        } else {
            brandingForm
                .inspector(isPresented: $state.showInspector) {
                    CompanyPayslipMiniPreview(state: state, showOpenPayslipFooter: true)
                        .inspectorColumnWidth(min: 330, ideal: 370, max: 420)
                }
                .navigationTitle("Company")
                .navigationSubtitle(state.companyProfile.companyName.isEmpty ? "Company & Payslip Branding" : state.companyProfile.companyName)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            state.selectedSection = .payslip
                        } label: {
                            Label("Preview Payslip", systemImage: "doc.text")
                        }
                        .help("Open full A4 payslip preview (⌘3)")

                        Button {
                            state.showInspector.toggle()
                        } label: {
                            Label("Inspector", systemImage: "sidebar.trailing")
                        }
                        .help("Toggle Live Payslip Preview (⌥⌘I)")
                    }
                }
        }
    }

    private var brandingForm: some View {
        Form {
            Section("Company Details") {
                TextField("Company Name", text: $state.companyProfile.companyName, prompt: Text("Albion Precision Engineering Ltd"))
                    .textFieldStyle(.roundedBorder)

                TextField("PAYE Reference", text: $state.companyProfile.payeRef, prompt: Text("120/AB12345"))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))

                TextField("Accounts Office Ref", text: $state.companyProfile.accountsOfficeRef, prompt: Text("120PA00012345"))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))

                TextField("Address Line 1", text: $state.companyProfile.addressLine1, prompt: Text("14 St Ann's Square"))
                    .textFieldStyle(.roundedBorder)

                TextField("Address Line 2", text: $state.companyProfile.addressLine2, prompt: Text("Manchester"))
                    .textFieldStyle(.roundedBorder)

                TextField("Postcode", text: $state.companyProfile.postcode, prompt: Text("M2 7HQ"))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
            }

            Section("Payslip Branding") {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("Company Logo") {
                        HStack(spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(state.companyLogoImage != nil ? Color.white : Color(nsColor: .controlBackgroundColor))
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)

                                if let logo = state.companyLogoImage {
                                    Image(nsImage: logo)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .padding(5)
                                } else {
                                    Image(systemName: "building.2")
                                        .font(.system(size: 15))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .frame(width: 72, height: 40)

                            Button("Choose Logo…") {
                                state.chooseCompanyLogoPanel()
                            }

                            if hasLogo {
                                Button("Remove") {
                                    state.removeCompanyLogo()
                                }
                            }
                        }
                    }

                    Text("PNG, JPEG, HEIC, TIFF, or PDF · Stored locally in Application Support.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("Accent Rule Color") {
                        HStack(spacing: 8) {
                            ForEach(BrandAccentPreset.allCases) { preset in
                                let isSelected = state.companyProfile.normalizedAccentHex == preset.hex
                                Button {
                                    state.companyProfile.accentHex = preset.hex
                                } label: {
                                    Circle()
                                        .fill(preset.color)
                                        .frame(width: 18, height: 18)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.white, lineWidth: isSelected ? 2 : 0)
                                                .padding(1)
                                        )
                                        .overlay(
                                            Circle()
                                                .strokeBorder(
                                                    isSelected ? preset.color : Color.primary.opacity(0.18),
                                                    lineWidth: isSelected ? 1.5 : 0.5
                                                )
                                        )
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain)
                                .help("\(preset.name) (\(preset.hex))")
                                .accessibilityLabel("\(preset.name) accent colour")
                            }

                            Divider()
                                .frame(height: 16)

                            ColorPicker("Custom Accent Color", selection: customAccentColorBinding, supportsOpacity: false)
                                .labelsHidden()
                                .help("Choose a custom brand colour")

                            Text(state.companyProfile.normalizedAccentHex)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 60, alignment: .trailing)
                        }
                    }

                    Text("Applied to the payslip top rule and section headings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                TextField(
                    "Payment Method Label",
                    text: $state.companyProfile.paymentMethodLabel,
                    prompt: Text("Bank transfer (BACS)")
                )
                .textFieldStyle(.roundedBorder)

                TextField(
                    "Payslip Footer Note",
                    text: $state.companyProfile.payslipFooterNote,
                    prompt: Text("Optional payroll contact email or note")
                )
                .textFieldStyle(.roundedBorder)
            }
        }
        .formStyle(.grouped)
    }
}

private struct CompanyPayslipMiniPreview: View {
    @ObservedObject var state: PayrollAppState
    let showOpenPayslipFooter: Bool

    private var accentColor: Color {
        state.companyProfile.accentColor
    }

    private var netPayText: String {
        if let res = state.latestValidResult {
            return MoneyFormat.gbp(res.netPayPence)
        }
        return "£2,600.14"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("LIVE PAYSLIP HEADER")
                    .font(.caption)
                    .fontWeight(.medium)
                    .tracking(0.6)
                    .foregroundStyle(.secondary)

                // Branded paper-white mini preview on desk backing
                VStack(alignment: .leading, spacing: 14) {
                    Rectangle()
                        .fill(accentColor)
                        .frame(height: 2.5)

                    HStack(alignment: .top, spacing: 10) {
                        HStack(alignment: .top, spacing: 8) {
                            if let logo = state.companyLogoImage {
                                Image(nsImage: logo)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: 68, maxHeight: 28, alignment: .leading)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(state.companyProfile.companyName.isEmpty ? "Example Employer Ltd" : state.companyProfile.companyName)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(.black)
                                    .lineLimit(2)

                                if !state.companyProfile.formattedAddress.isEmpty {
                                    Text(state.companyProfile.formattedAddress)
                                        .font(.system(size: 8.5))
                                        .foregroundStyle(Color(white: 0.42))
                                        .lineLimit(2)
                                }

                                let paye = state.companyProfile.payeRef.trimmingCharacters(in: .whitespacesAndNewlines)
                                Text("PAYE Ref \(paye.isEmpty ? "120/AB12345" : paye)")
                                    .font(.system(size: 8.5, design: .monospaced))
                                    .foregroundStyle(Color(white: 0.38))
                            }
                        }

                        Spacer(minLength: 6)

                        VStack(alignment: .trailing, spacing: 2) {
                            Text("PAYSLIP")
                                .font(.system(size: 9, weight: .semibold))
                                .tracking(1.2)
                                .foregroundStyle(accentColor)
                            Text("2026–27 · \(state.frequency.periodUnitName) \(state.periodNumber)")
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundStyle(.black)
                            Text(state.employee.paymentDate)
                                .font(.system(size: 8.5))
                                .foregroundStyle(Color(white: 0.42))
                        }
                    }

                    Rectangle()
                        .fill(Color.black)
                        .frame(height: 0.75)

                    // Mini Net Pay Band
                    VStack(spacing: 0) {
                        Rectangle().fill(Color.black).frame(height: 1)
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 1.5) {
                                Text("NET PAY")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .tracking(1.1)
                                    .foregroundStyle(accentColor)
                                Text(state.companyProfile.effectivePaymentMethodLabel)
                                    .font(.system(size: 8.5))
                                    .foregroundStyle(Color(white: 0.42))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Text(netPayText)
                                .font(.system(size: 16, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.black)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(Color(red: 0.969, green: 0.973, blue: 0.980))
                        Rectangle().fill(Color.black).frame(height: 1)
                    }

                    // Mini Colophon
                    VStack(alignment: .leading, spacing: 4) {
                        if let note = state.companyProfile.effectiveFooterNote {
                            Text(note)
                                .font(.system(size: 8))
                                .foregroundStyle(Color(white: 0.44))
                                .lineLimit(2)
                        }
                        Rectangle().fill(Color(white: 0.90)).frame(height: 0.5)
                        Text("Strictly Private & Confidential")
                            .font(.system(size: 7.5, weight: .medium))
                            .foregroundStyle(Color(white: 0.50))
                    }
                }
                .padding(18)
                .background(Color.white)
                .environment(\.colorScheme, .light)
                .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
                .shadow(color: .black.opacity(0.07), radius: 10, y: 4)

                Text("Changes save automatically to Application Support and update all future PDF payslips. HMRC files in ~/HMRC/ are never modified.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showOpenPayslipFooter {
                VStack(spacing: 0) {
                    Divider()
                    Button("Preview Full Payslip") {
                        state.selectedSection = .payslip
                    }
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .background(.bar)
            }
        }
    }
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Navigation Destination & Supporting Models

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case calculator
    case employees
    case payslip
    case rtiXml

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calculator: return "Calculator"
        case .employees: return "Employees"
        case .payslip: return "Payslip"
        case .rtiXml: return "RTI XML"
        }
    }

    var icon: String {
        switch self {
        case .calculator: return "sterlingsign.circle"
        case .employees: return "person.2"
        case .payslip: return "doc.text"
        case .rtiXml: return "chevron.left.forwardslash.chevron.right"
        }
    }

    var shortcutDigit: KeyEquivalent {
        switch self {
        case .calculator: return "1"
        case .employees: return "2"
        case .payslip: return "3"
        case .rtiXml: return "4"
        }
    }
}

enum PayInputBasis: String, CaseIterable, Identifiable {
    case perPeriod = "Per Period"
    case annual = "Annual"

    var id: String { rawValue }
}

struct ExportToast: Equatable, Identifiable {
    let id: UUID
    let filename: String
    let url: URL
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
    @Published var selectedSection: AppSection = .calculator
    @Published var columnVisibility: NavigationSplitViewVisibility = .all
    @Published var showInspector: Bool = true

    // Employer & Employee Context
    @Published var employer = FpsEmployerInfo()
    @Published var employee = FpsEmployeeInfo()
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
    @Published var periodNumber: Int = 1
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

    var selectedTableEmployee: ImportedEmployee? {
        guard let id = selectedEmployeeTableId, let snapshot else { return nil }
        return snapshot.employees.first { $0.id == id }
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
        employer = FpsEmployerInfo()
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
        toastDismissTask?.cancel()
        let toast = ExportToast(id: UUID(), filename: url.lastPathComponent, url: url)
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

    func loadSampleCompany() {
        let sample = SampleCompany.snapshot()
        snapshot = sample
        importErrorMessage = nil
        if let firstEmployer = sample.employers.first {
            employer = firstEmployer.toFpsEmployerInfo()
        }
        selectedEmployeeTableId = sample.employees.first?.id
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
            selectedSection = .employees
        } catch {
            importErrorMessage = error.localizedDescription
            showError(title: "Could Not Open HMRC Database", message: error.localizedDescription)
        }
    }

    func loadEmployeeIntoCalculator(_ emp: ImportedEmployee, navigateTo destination: AppSection = .calculator) {
        loadedEmployeeId = emp.id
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

        let sheet = PayslipPaperView(
            employer: employer,
            employee: employee,
            input: currentPayslipInput,
            result: result,
            ytdPayPence: ytdTaxablePayPence + result.taxablePayPence,
            ytdTaxPence: ytdTaxPaidPence + result.payeTaxPence,
            ytdEeNiPence: ytdEeNiPence + result.employeeNiPence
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

        if wrotePdf {
            showExportToast(for: url)
        } else {
            showError(
                title: "Could Not Export Payslip PDF",
                message: "Unable to create PDF at \"\(url.lastPathComponent)\". Check write permissions and try again."
            )
        }
    }

    func printPayslip() {
        guard let result = latestValidResult else { return }
        let sheet = PayslipPaperView(
            employer: employer,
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

            Text("Saved \(toast.filename)")
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)

            Divider()
                .frame(height: 14)

            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([toast.url])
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

    var body: some View {
        if let employees = state.snapshot?.employees, !employees.isEmpty {
            Menu {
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
            } label: {
                Label(state.employee.fullName, systemImage: "person.crop.circle")
            }
            .help("Switch active employee from loaded payroll database")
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

    private var payeRefBinding: Binding<String> {
        Binding(
            get: { state.employer.payeReference },
            set: { raw in
                let (officeNo, officeRef) = RtiXmlGenerator.splitPayeRef(raw)
                state.employer.taxOfficeNumber = officeNo
                state.employer.taxOfficeReference = officeRef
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
                        TextField("Company Ltd", text: $state.employer.employerName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 238)
                    }

                    LabeledContent("PAYE Reference") {
                        TextField("120/AB12345", text: payeRefBinding)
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

// MARK: - 2. Employees & Read-Only HMRC SQLite Import

struct EmployeesWorkspaceView: View {
    @ObservedObject var state: PayrollAppState

    private var sortedEmployees: [ImportedEmployee] {
        state.filteredEmployees.sorted(using: state.employeeSortOrder)
    }

    private var hasDefaultHmrcDb: Bool {
        HmrcImporter.firstExistingDefaultPath() != nil
    }

    var body: some View {
        Group {
            if let snapshot = state.snapshot {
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
                            Text("Read-only")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color(nsColor: .windowBackgroundColor))

                        Divider()
                    }

                    if sortedEmployees.isEmpty {
                        ContentUnavailableView {
                            Label("No Employees", systemImage: "person.slash")
                        } description: {
                            Text(snapshot.employees.isEmpty
                                ? "This HMRC database has 0 employee records for 2026–27."
                                : "No employees match \"\(state.searchQuery)\".")
                        } actions: {
                            if snapshot.employees.isEmpty {
                                HStack(spacing: 10) {
                                    Button("Open Another DB…") {
                                        state.openHmrcDatabasePanel()
                                    }
                                    .buttonStyle(.borderedProminent)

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
                        Table(sortedEmployees, selection: $state.selectedEmployeeTableId, sortOrder: $state.employeeSortOrder) {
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
                            }
                        } primaryAction: { ids in
                            if let id = ids.first,
                               let emp = snapshot.employees.first(where: { $0.id == id }) {
                                state.loadEmployeeIntoCalculator(emp, navigateTo: .calculator)
                            }
                        }
                    }
                }
            } else {
                ContentUnavailableView {
                    Label("No Payroll Database Loaded", systemImage: "externaldrive.badge.checkmark")
                } description: {
                    Text(state.importErrorMessage ?? "Open an HMRC Basic PAYE Tools sqlite3.db file strictly read-only, or load sample employees to explore.")
                } actions: {
                    HStack(spacing: 10) {
                        Button("Open HMRC sqlite3.db…") {
                            state.openHmrcDatabasePanel()
                        }
                        .buttonStyle(.borderedProminent)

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
            }
        }
        .inspector(isPresented: $state.showInspector) {
            Group {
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
            .inspectorColumnWidth(min: 330, ideal: 370, max: 420)
        }
        .navigationTitle("Employees")
        .navigationSubtitle(state.snapshot.map { "\($0.employees.count) employees · \($0.sourcePath)" } ?? "HMRC Basic PAYE Tools Read-Only Import")
        .searchable(text: $state.searchQuery, prompt: "Filter employees")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    state.loadDefaultHmrcDatabase()
                } label: {
                    Label("Load ~/HMRC/ DB", systemImage: "externaldrive")
                }
                .help("Detect and open HMRC sqlite3.db in ~/HMRC/ (read-only)")

                Button {
                    state.openHmrcDatabasePanel()
                } label: {
                    Label("Open HMRC DB", systemImage: "folder")
                }
                .help("Open an HMRC sqlite3.db file strictly read-only (⌘O)")

                Button {
                    state.loadSampleCompany()
                } label: {
                    Label("Sample Data", systemImage: "person.3")
                }
                .help("Load built-in 2026–27 sample UK company")

                Button {
                    state.showInspector.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.trailing")
                }
                .help("Toggle Employee Inspector (⌥⌘I)")
            }
        }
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
    let employee: FpsEmployeeInfo
    let input: PayslipInput
    let result: PayslipResult
    let ytdPayPence: Int64
    let ytdTaxPence: Int64
    let ytdEeNiPence: Int64

    private let britishSlate = Color(red: 0.078, green: 0.141, blue: 0.278) // #142447
    private let netBandTint = Color(red: 0.969, green: 0.973, blue: 0.980)  // #F7F8FA
    private let subtleRule = Color(white: 0.90)
    private let dividerRule = Color(white: 0.84)

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Top 2.5pt deep British slate stationery rule
            Rectangle()
                .fill(britishSlate)
                .frame(height: 2.5)

            // Masthead
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(employer.employerName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.black)
                    Text("PAYE Ref \(employer.taxOfficeNumber)/\(employer.taxOfficeReference)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Color(white: 0.38))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("PAYSLIP")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.6)
                        .foregroundStyle(britishSlate)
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
                            .foregroundStyle(britishSlate)
                        Text("Paid by bank transfer")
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
            VStack(spacing: 8) {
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

struct RtiXmlWorkspaceView: View {
    @ObservedObject var state: PayrollAppState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let xml = state.generatedFpsXml
        let lineCount = max(1, xml.split(separator: "\n", omittingEmptySubsequences: false).count - (xml.hasSuffix("\n") ? 1 : 0))
        let lineNumbers = (1...lineCount).map(String.init).joined(separator: "\n")
        let highlighted = XmlSyntaxHighlighter.highlight(xml, colorScheme: colorScheme)
        let isWellFormed = RtiXmlGenerator.validateWellFormed(xml)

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

private enum XmlSyntaxHighlighter {
    static func highlight(_ xml: String, colorScheme: ColorScheme) -> AttributedString {
        var result = AttributedString()

        let tagColor: Color = colorScheme == .dark
            ? Color(red: 0.56, green: 0.67, blue: 0.98)
            : Color(red: 0.16, green: 0.27, blue: 0.64)
        let attrColor: Color = colorScheme == .dark
            ? Color(red: 0.42, green: 0.80, blue: 0.78)
            : Color(red: 0.07, green: 0.46, blue: 0.48)
        let stringColor: Color = colorScheme == .dark
            ? Color(red: 0.92, green: 0.66, blue: 0.44)
            : Color(red: 0.68, green: 0.34, blue: 0.08)
        let punctColor: Color = .secondary
        let commentColor: Color = colorScheme == .dark
            ? Color(white: 0.56)
            : Color(white: 0.48)

        let chars = Array(xml)
        let count = chars.count
        var i = 0

        func appendChunk(_ text: String, color: Color? = nil, weight: Font.Weight? = nil, italic: Bool = false) {
            guard !text.isEmpty else { return }
            var attr = AttributedString(text)
            if let color {
                attr.foregroundColor = color
            }
            if italic {
                attr.font = .system(size: 12, design: .monospaced).italic()
            } else if let weight {
                attr.font = .system(size: 12, weight: weight, design: .monospaced)
            }
            result.append(attr)
        }

        while i < count {
            if chars[i] == "<" {
                // Comment <!-- ... -->
                if i + 3 < count && chars[i + 1] == "!" && chars[i + 2] == "-" && chars[i + 3] == "-" {
                    let start = i
                    i += 4
                    while i + 2 < count && !(chars[i] == "-" && chars[i + 1] == "-" && chars[i + 2] == ">") {
                        i += 1
                    }
                    i = min(count, i + 3)
                    appendChunk(String(chars[start..<i]), color: commentColor, italic: true)
                    continue
                }

                // Processing instruction <? ... ?>
                if i + 1 < count && chars[i + 1] == "?" {
                    let start = i
                    i += 2
                    while i + 1 < count && !(chars[i] == "?" && chars[i + 1] == ">") {
                        i += 1
                    }
                    i = min(count, i + 2)
                    appendChunk(String(chars[start..<i]), color: punctColor)
                    continue
                }

                // Opening or closing tag
                if i + 1 < count && chars[i + 1] == "/" {
                    appendChunk("</", color: punctColor)
                    i += 2
                } else {
                    appendChunk("<", color: punctColor)
                    i += 1
                }

                // Tag name
                let nameStart = i
                while i < count && !chars[i].isWhitespace && chars[i] != ">" && chars[i] != "/" {
                    i += 1
                }
                appendChunk(String(chars[nameStart..<i]), color: tagColor)

                // Attributes until '>'
                while i < count && chars[i] != ">" {
                    if chars[i] == "/" && i + 1 < count && chars[i + 1] == ">" {
                        appendChunk("/>", color: punctColor)
                        i += 2
                        break
                    }
                    if chars[i].isWhitespace {
                        let wsStart = i
                        while i < count && chars[i].isWhitespace { i += 1 }
                        appendChunk(String(chars[wsStart..<i]))
                        continue
                    }
                    if chars[i] == "=" {
                        appendChunk("=", color: punctColor)
                        i += 1
                        continue
                    }
                    if chars[i] == "\"" || chars[i] == "'" {
                        let quote = chars[i]
                        let qStart = i
                        i += 1
                        while i < count && chars[i] != quote { i += 1 }
                        if i < count { i += 1 }
                        appendChunk(String(chars[qStart..<i]), color: stringColor)
                        continue
                    }
                    let attrStart = i
                    while i < count && !chars[i].isWhitespace && chars[i] != "=" && chars[i] != ">" && chars[i] != "/" {
                        i += 1
                    }
                    appendChunk(String(chars[attrStart..<i]), color: attrColor)
                }

                if i < count && chars[i] == ">" {
                    appendChunk(">", color: punctColor)
                    i += 1
                }
            } else {
                // Element text payload
                let textStart = i
                while i < count && chars[i] != "<" {
                    i += 1
                }
                let raw = String(chars[textStart..<i])
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty && isNumericPayload(trimmed) {
                    appendChunk(raw, color: .primary, weight: .medium)
                } else {
                    appendChunk(raw, color: .primary)
                }
            }
        }

        return result
    }

    private static func isNumericPayload(_ s: String) -> Bool {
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

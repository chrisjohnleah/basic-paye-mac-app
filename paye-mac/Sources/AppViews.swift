import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Swiss Minimalist Design System Tokens (Adaptive Light & Dark)

enum Theme {
    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            }
        )
    }

    private static func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    // Surfaces
    static let canvasBackground = adaptive(light: hex(0xF8FAFC), dark: .windowBackgroundColor)
    static let cardBackground = adaptive(light: hex(0xFFFFFF), dark: .controlBackgroundColor)
    static let subtleSurface = adaptive(light: hex(0xF1F5F9), dark: NSColor.white.withAlphaComponent(0.055))
    static let cardBorder = adaptive(light: hex(0xE2E8F0), dark: NSColor.labelColor.withAlphaComponent(0.10))
    static let hairlineDivider = adaptive(light: hex(0xE2E8F0), dark: NSColor.labelColor.withAlphaComponent(0.08))
    static let cardShadow = adaptive(light: NSColor.black.withAlphaComponent(0.04), dark: NSColor.black.withAlphaComponent(0.22))

    // Typography
    static let primaryInk = adaptive(light: hex(0x0F172A), dark: .labelColor)
    static let secondaryInk = adaptive(light: hex(0x475569), dark: .secondaryLabelColor)
    static let tertiaryInk = adaptive(light: hex(0x64748B), dark: .tertiaryLabelColor)

    // Brand & Semantic Accents (WCAG >= 4.5:1 text contrast in both appearances)
    static let trustNavy = adaptive(light: hex(0x0F172A), dark: hex(0xF8FAFC))
    static let royalBlue = adaptive(light: hex(0x1E3A8A), dark: hex(0x60A5FA))
    static let royalBlueSoft = adaptive(light: hex(0x1E3A8A, alpha: 0.08), dark: hex(0x60A5FA, alpha: 0.16))
    static let refinedGold = adaptive(light: hex(0xA16207), dark: hex(0xFACC15))
    static let refinedGoldSoft = adaptive(light: hex(0xA16207, alpha: 0.10), dark: hex(0xFACC15, alpha: 0.15))
    static let emerald = adaptive(light: hex(0x059669), dark: hex(0x34D399))
    static let emeraldText = adaptive(light: hex(0x047857), dark: hex(0x34D399))
    static let emeraldSoft = adaptive(light: hex(0x059669, alpha: 0.10), dark: hex(0x34D399, alpha: 0.14))
    static let destructive = adaptive(light: hex(0xDC2626), dark: hex(0xF87171))
    static let destructiveSoft = adaptive(light: hex(0xDC2626, alpha: 0.09), dark: hex(0xF87171, alpha: 0.15))

    // Pay Distribution Bar Segments
    static let segNet = adaptive(light: hex(0x059669), dark: hex(0x10B981))
    static let segTax = adaptive(light: hex(0x1E3A8A), dark: hex(0x3B82F6))
    static let segNi = adaptive(light: hex(0x475569), dark: hex(0x94A3B8))
    static let segLoan = adaptive(light: hex(0xA16207), dark: hex(0xEAB308))
    static let segPension = adaptive(light: hex(0x0D9488), dark: hex(0x2DD4BF))
}

// MARK: - Navigation Destination

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case calculator
    case employees
    case payslip
    case rtiXml

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calculator: return "Payslip Calculator"
        case .employees: return "Employees & HMRC Import"
        case .payslip: return "Payslip Preview & PDF"
        case .rtiXml: return "RTI FPS XML"
        }
    }

    var shortTitle: String {
        switch self {
        case .calculator: return "Payslip Calculator"
        case .employees: return "Employees"
        case .payslip: return "Payslip & PDF"
        case .rtiXml: return "RTI FPS XML"
        }
    }

    var icon: String {
        switch self {
        case .calculator: return "sterlingsign.circle"
        case .employees: return "person.2.crop.square.stack"
        case .payslip: return "doc.richtext"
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

// MARK: - Shared App State (@MainActor ObservableObject)

@MainActor
final class PayrollAppState: ObservableObject {
    @Published var selectedSection: AppSection = .calculator
    @Published var columnVisibility: NavigationSplitViewVisibility = .all

    // Employer & Employee Context
    @Published var employer = FpsEmployerInfo()
    @Published var employee = FpsEmployeeInfo()
    @Published var loadedEmployeeId: Int64?

    // Calculator Inputs (initialized to HMRC 2026-27 £3,500/mo worked example)
    @Published var grossPayText: String = "3500.00"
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

    // Optional YTD Carry-Forward (populated when an employee is loaded from HMRC/Sample)
    @Published var ytdTaxablePayPence: Int64 = 0
    @Published var ytdTaxPaidPence: Int64 = 0
    @Published var ytdNiPayPence: Int64 = 0
    @Published var ytdEeNiPence: Int64 = 0
    @Published var ytdErNiPence: Int64 = 0

    // HMRC Import & Employees Table State
    @Published var snapshot: PayrollSnapshot?
    @Published var searchQuery: String = ""
    @Published var selectedEmployeeTableId: ImportedEmployee.ID?
    @Published var importBannerMessage: String?
    @Published var importErrorMessage: String?

    // Transient UI Feedback
    @Published var pdfStatusMessage: String?
    @Published var xmlCopiedRecently: Bool = false

    // MARK: Computed Validation & Live Calculation

    var parsedGrossPence: Int64? {
        guard let p = MoneyFormat.parsePoundsToPence(grossPayText), p >= 0 else { return nil }
        return p
    }

    var grossValidationError: String? {
        if parsedGrossPence == nil {
            return "Enter a valid non-negative GBP amount (for example 3500 or 3,500.00)."
        }
        return nil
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
        if case .success(let res) = currentCalculation {
            return res
        }
        return nil
    }

    var generatedFpsXml: String {
        guard let result = latestValidResult else {
            return "<!-- Fix calculation inputs (Gross Pay or Tax Code) to generate RTI FPS XML preview. -->\n"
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

    func applyQuickGross(_ pounds: Int) {
        grossPayText = "\(pounds).00"
    }

    func resetToHmrcExample() {
        loadedEmployeeId = nil
        employee = FpsEmployeeInfo()
        grossPayText = "3500.00"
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
        ytdTaxablePayPence = 0
        ytdTaxPaidPence = 0
        ytdNiPayPence = 0
        ytdEeNiPence = 0
        ytdErNiPence = 0
    }

    func loadSampleCompany() {
        let sample = SampleCompany.snapshot()
        snapshot = sample
        importErrorMessage = nil
        importBannerMessage = "Loaded sample company with \(sample.employees.count) UK employees (in-memory, read-only)."
        if let firstEmployer = sample.employers.first {
            employer = firstEmployer.toFpsEmployerInfo()
        }
        selectedEmployeeTableId = sample.employees.first?.id
    }

    func loadDefaultHmrcDatabase() {
        if let path = HmrcImporter.firstExistingDefaultPath() {
            importDatabase(at: path)
        } else {
            importBannerMessage = nil
            importErrorMessage = "No HMRC Basic PAYE Tools database found in ~/HMRC/. Choose \"Open HMRC sqlite3.db…\" or load the Sample Company."
        }
    }

    func openHmrcDatabasePanel() {
        let panel = NSOpenPanel()
        panel.title = "Open HMRC Basic PAYE Tools Database (Read-Only)"
        panel.message = "Basic PAYE Native opens sqlite3.db strictly read-only and never modifies HMRC files."
        panel.prompt = "Import Read-Only"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "db") ?? .data,
            UTType(filenameExtension: "sqlite") ?? .data,
            UTType(filenameExtension: "sqlite3") ?? .data,
            .data,
        ]
        if let defaultPath = HmrcImporter.firstExistingDefaultPath() {
            panel.directoryURL = URL(fileURLWithPath: defaultPath).deletingLastPathComponent()
        } else {
            let hmrcDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("HMRC")
            if FileManager.default.fileExists(atPath: hmrcDir.path) {
                panel.directoryURL = hmrcDir
            }
        }
        if panel.runModal() == .OK, let url = panel.url {
            importDatabase(at: url.path)
        }
    }

    func importDatabase(at path: String) {
        do {
            let snap = try HmrcImporter.importDatabase(at: path)
            snapshot = snap
            importErrorMessage = nil
            if let emp = snap.employers.first {
                employer = emp.toFpsEmployerInfo()
            }
            selectedEmployeeTableId = snap.employees.first?.id
            if snap.employers.isEmpty && snap.employees.isEmpty {
                importBannerMessage = "Opened \(snap.sourceLabel) read-only — database schema verified, 0 employers and 0 employees stored."
            } else {
                importBannerMessage = "Imported \(snap.employers.count) employer(s) and \(snap.employees.count) employee(s) strictly read-only from \(snap.sourceLabel)."
            }
        } catch {
            importBannerMessage = nil
            importErrorMessage = error.localizedDescription
        }
    }

    func loadEmployeeIntoCalculator(_ emp: ImportedEmployee, navigateTo destination: AppSection) {
        if let matchingEmployer = snapshot?.employers.first(where: { $0.id == emp.employerId }) ?? snapshot?.employers.first {
            employer = matchingEmployer.toFpsEmployerInfo()
        }
        loadedEmployeeId = emp.id
        employee = emp.toFpsEmployeeInfo(paymentDate: "2026-06-30")
        frequency = emp.parsedFrequency
        taxCodeText = emp.taxCode.isEmpty ? "1257L" : emp.taxCode
        w1m1 = emp.w1m1
        niCategory = emp.parsedNiCategory
        directorAnnual = emp.parsedDirectorMethod == .annual
        studentLoan = emp.parsedStudentLoan
        postgradLoan = emp.postgradLoan

        if let suggested = emp.suggestedGrossPayPence {
            grossPayText = MoneyFormat.rtiDecimal(suggested)
            periodNumber = 3
        } else if emp.ytdPayPence > 0 {
            // Reasonable default period estimate if imported from real HMRC DB
            grossPayText = MoneyFormat.rtiDecimal(emp.ytdPayPence)
            periodNumber = 1
        }

        ytdTaxablePayPence = emp.ytdPayPence
        ytdTaxPaidPence = emp.ytdTaxPence
        ytdNiPayPence = emp.ytdNiPayPence
        ytdEeNiPence = emp.ytdEeNiPence
        ytdErNiPence = emp.ytdErNiPence

        if emp.ytdPensionPaidPence > 0 && emp.ytdPensionNotPaidPence == 0 {
            pensionScheme = .netPay
        } else if emp.ytdPensionNotPaidPence > 0 {
            pensionScheme = .reliefAtSource
        }

        selectedSection = destination
    }

    func copyXmlToClipboard() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(generatedFpsXml, forType: .string)
        xmlCopiedRecently = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            xmlCopiedRecently = false
        }
    }

    func exportXmlToFile() {
        let panel = NSSavePanel()
        panel.title = "Export RTI FPS XML Preview"
        panel.nameFieldStringValue = "FPS-2026-27-\(employee.payrollId)-P\(periodNumber).xml"
        panel.allowedContentTypes = [.xml]
        if panel.runModal() == .OK, let url = panel.url {
            try? generatedFpsXml.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    func exportPayslipPdf() {
        guard let result = latestValidResult else { return }
        let panel = NSSavePanel()
        panel.title = "Export Payslip PDF"
        let safeName = employee.fullName.replacingOccurrences(of: " ", with: "-")
        panel.nameFieldStringValue = "Payslip-2026-27-\(safeName)-P\(periodNumber).pdf"
        panel.allowedContentTypes = [.pdf]

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let paperView = PayslipPaperSheet(
            employer: employer,
            employee: employee,
            input: currentPayslipInput,
            result: result,
            forPrintOrPdf: true
        )
        .frame(width: 595)
        .background(Color.white)
        .environment(\.colorScheme, .light)

        let renderer = ImageRenderer(content: paperView)
        renderer.scale = 2.0

        var succeeded = false
        renderer.render { size, renderInContext in
            let pageWidth: CGFloat = 595.28 // A4 width in points
            let pageHeight: CGFloat = max(841.89, size.height + 48)
            var mediaBox = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
            guard let pdfContext = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else { return }
            pdfContext.beginPDFPage(nil)
            pdfContext.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            pdfContext.fill(mediaBox)
            let xOffset = (pageWidth - size.width) / 2
            let yOffset = pageHeight - size.height - 24
            pdfContext.translateBy(x: xOffset, y: yOffset)
            renderInContext(pdfContext)
            pdfContext.endPDFPage()
            pdfContext.closePDF()
            succeeded = true
        }

        if succeeded {
            pdfStatusMessage = "Saved PDF to \(url.lastPathComponent)"
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3.5))
                if pdfStatusMessage == "Saved PDF to \(url.lastPathComponent)" {
                    pdfStatusMessage = nil
                }
            }
        }
    }

    func printPayslip() {
        guard let result = latestValidResult else { return }

        let paperView = PayslipPaperSheet(
            employer: employer,
            employee: employee,
            input: currentPayslipInput,
            result: result,
            forPrintOrPdf: true
        )
        .frame(width: 550)
        .background(Color.white)
        .environment(\.colorScheme, .light)

        let hosting = NSHostingView(rootView: paperView)
        let fitting = hosting.fittingSize
        hosting.frame = NSRect(x: 0, y: 0, width: 550, height: max(740, fitting.height))

        let printInfo = NSPrintInfo.shared.copy() as! NSPrintInfo
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .fit
        printInfo.isHorizontallyCentered = true
        printInfo.isVerticallyCentered = false
        printInfo.topMargin = 28
        printInfo.bottomMargin = 28
        printInfo.leftMargin = 24
        printInfo.rightMargin = 24

        let op = NSPrintOperation(view: hosting, printInfo: printInfo)
        op.jobTitle = "Payslip — \(employee.fullName) (\(TaxYear2026.label))"
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        if let window = NSApp.keyWindow {
            op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
    }
}

// MARK: - Root Shell (NavigationSplitView)

struct RootContentView: View {
    @ObservedObject var state: PayrollAppState

    var body: some View {
        NavigationSplitView(columnVisibility: $state.columnVisibility) {
            SidebarView(state: state)
                .navigationSplitViewColumnWidth(min: 230, ideal: 248, max: 280)
        } detail: {
            Group {
                switch state.selectedSection {
                case .calculator:
                    CalculatorView(state: state)
                case .employees:
                    EmployeesView(state: state)
                case .payslip:
                    PayslipPreviewView(state: state)
                case .rtiXml:
                    RtiXmlView(state: state)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvasBackground)
            .navigationTitle(state.selectedSection.title)
        }
        .navigationSplitViewStyle(.balanced)
    }
}

// MARK: - Sidebar

private struct SidebarView: View {
    @ObservedObject var state: PayrollAppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // App Identity Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.royalBlue)
                        .frame(width: 30, height: 30)
                    Image(systemName: "sterlingsign")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Basic PAYE")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.primaryInk)
                    Text("Tax Year \(TaxYear2026.label)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.secondaryInk)
                }

                Spacer(minLength: 4)

                Text(TaxYear2026.rtiCode)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.royalBlue)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Theme.royalBlueSoft, in: Capsule())
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)

            Divider()
                .opacity(0.6)

            // Primary Destinations
            List(selection: Binding<AppSection?>(
                get: { state.selectedSection },
                set: { if let next = $0 { state.selectedSection = next } }
            )) {
                Section("Workspace") {
                    ForEach(AppSection.allCases) { section in
                        Label {
                            Text(section.title)
                                .font(.system(size: 13, weight: .medium))
                        } icon: {
                            Image(systemName: section.icon)
                                .font(.system(size: 13, weight: .medium))
                        }
                        .tag(section)
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()
                .opacity(0.6)

            // Subtle Status Footer Pill
            HStack(spacing: 7) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.emeraldText)
                    .accessibilityHidden(true)
                Text("Tax Year \(TaxYear2026.label) • Read-Only Safe")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.secondaryInk)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.emeraldSoft.opacity(0.6))
        }
    }
}

// MARK: - Shared Swiss Card Primitives

private struct SwissCard<Content: View>: View {
    let padding: CGFloat
    @ViewBuilder let content: Content

    init(padding: CGFloat = 20, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Theme.cardBorder, lineWidth: 1)
            )
            .shadow(color: Theme.cardShadow, radius: 6, x: 0, y: 2)
    }
}

private struct SectionEyebrow: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(Theme.secondaryInk)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.tertiaryInk)
            }
        }
    }
}

private struct StatusPill: View {
    let icon: String
    let text: String
    let foreground: Color
    let background: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(background, in: Capsule())
    }
}

// MARK: - View 1: Payslip Calculator

struct CalculatorView: View {
    @ObservedObject var state: PayrollAppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let quickAmounts = [2500, 3500, 5000, 8000]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header strip
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("UK PAYE & National Insurance Calculator")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Theme.primaryInk)
                        Text(activeContextSubtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondaryInk)
                    }
                    Spacer()
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            state.resetToHmrcExample()
                        }
                    } label: {
                        Label("HMRC £3,500 Example", systemImage: "arrow.counterclockwise")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }

                // 2-Column Swiss Layout
                HStack(alignment: .top, spacing: 20) {
                    calculatorInputColumn
                        .frame(minWidth: 360, idealWidth: 400, maxWidth: 430)

                    calculatorResultsColumn
                        .frame(minWidth: 420, maxWidth: .infinity)
                }
            }
            .padding(24)
            .frame(maxWidth: 1320)
            .frame(maxWidth: .infinity)
        }
    }

    private var activeContextSubtitle: String {
        if state.loadedEmployeeId != nil {
            return "Calculating for \(state.employee.fullName) (\(state.employee.payrollId)) • \(state.employer.employerName)"
        }
        return "2026–27 integer-pence HMRC engine • rUK, Scotland SRIT & Wales WRIT"
    }

    // MARK: Left Column — Inputs Form

    private var calculatorInputColumn: some View {
        VStack(spacing: 16) {
            // Gross Pay & Frequency Card
            SwissCard(padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    SectionEyebrow(title: "Earnings & Pay Period", trailing: state.frequency.rtiCode)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Gross Pay (GBP)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.secondaryInk)

                        HStack(spacing: 8) {
                            Text("£")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Theme.secondaryInk)
                            TextField("3500.00", text: $state.grossPayText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 18, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Theme.primaryInk)
                                .accessibilityLabel("Gross pay in pounds")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    state.grossValidationError == nil ? Theme.cardBorder : Theme.destructive,
                                    lineWidth: 1
                                )
                        )

                        if let err = state.grossValidationError {
                            Label(err, systemImage: "exclamationmark.circle.fill")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.destructive)
                        }

                        // Quick-pick pills
                        HStack(spacing: 6) {
                            ForEach(quickAmounts, id: \.self) { amount in
                                let isSelected = state.parsedGrossPence == Int64(amount) * 100
                                Button {
                                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.14)) {
                                        state.applyQuickGross(amount)
                                    }
                                } label: {
                                    Text("£\(amount.formatted())")
                                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 5)
                                        .foregroundStyle(isSelected ? .white : Theme.primaryInk)
                                        .background(
                                            isSelected ? Theme.royalBlue : Theme.subtleSurface,
                                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(isSelected ? Theme.royalBlue : Theme.cardBorder, lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Set gross pay to \(amount) pounds")
                            }
                        }
                        .padding(.top, 2)
                    }

                    Divider().background(Theme.hairlineDivider)

                    // Pay Frequency Segmented Control
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Pay Frequency")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.secondaryInk)
                        Picker("Pay Frequency", selection: $state.frequency) {
                            ForEach(PayFrequency.allCases) { freq in
                                Text(freq.label).tag(freq)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    // Pay Period Stepper
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Tax Period")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.primaryInk)
                            Text("\(state.frequency.periodUnitName) \(state.periodNumber) of \(state.frequency.periodsPerYear)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Theme.secondaryInk)
                        }
                        Spacer()
                        Stepper(
                            "",
                            value: $state.periodNumber,
                            in: 1...Int(state.frequency.periodsPerYear)
                        )
                        .labelsHidden()
                        .accessibilityLabel("Tax period number")
                    }
                }
            }

            // Tax & National Insurance Card
            SwissCard(padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        SectionEyebrow(title: "Tax Code & Class 1 NI")
                        if case .success(let parsed) = state.parsedTaxCodeResult {
                            Text(parsed.region.badgeLabel)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.royalBlue)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Theme.royalBlueSoft, in: Capsule())
                        }
                    }

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Tax Code")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.secondaryInk)
                            TextField("1257L", text: $state.taxCodeText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.primaryInk)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(
                                            state.taxCodeError == nil ? Theme.cardBorder : Theme.destructive,
                                            lineWidth: 1
                                        )
                                )
                                .accessibilityLabel("UK PAYE tax code")
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text("Basis")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.secondaryInk)
                            Toggle("W1 / M1", isOn: $state.w1m1)
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .padding(.vertical, 4)
                                .accessibilityLabel("Week 1 or Month 1 non-cumulative tax basis")
                        }
                    }

                    if let taxErr = state.taxCodeError {
                        Label(taxErr, systemImage: "exclamationmark.circle.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.destructive)
                    }

                    Divider().background(Theme.hairlineDivider)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("National Insurance Category")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.secondaryInk)
                        Picker("NI Category", selection: $state.niCategory) {
                            ForEach(NiCategory.allCases) { cat in
                                Text(cat.displayTitle).tag(cat)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Toggle(isOn: $state.directorAnnual) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Director Annual Method (AN)")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.primaryInk)
                            Text("Assesses cumulative NI against annual thresholds (£12,570 PT / £5,000 ST)")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.secondaryInk)
                        }
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }

            // Student Loans & Workplace Pension Card
            SwissCard(padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    SectionEyebrow(title: "Loans & Workplace Pension")

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Student Loan")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.secondaryInk)
                            Picker("Student Loan Plan", selection: $state.studentLoan) {
                                ForEach(StudentLoanPlan.allCases) { plan in
                                    Text(plan.label).tag(plan)
                                }
                            }
                            .labelsHidden()
                        }

                        Spacer()

                        Toggle("Postgrad Loan (6%)", isOn: $state.postgradLoan)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .padding(.top, 16)
                    }

                    Divider().background(Theme.hairlineDivider)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Workplace Pension Scheme")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.secondaryInk)
                        Picker("Pension Scheme", selection: $state.pensionScheme) {
                            ForEach(PensionScheme.allCases) { scheme in
                                Text(scheme.rawValue).tag(scheme)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    if state.pensionScheme != .none {
                        HStack {
                            Text("Pensionable Basis")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.secondaryInk)
                            Spacer()
                            Picker("Pension Basis", selection: $state.pensionBasis) {
                                ForEach(PensionBasis.allCases) { basis in
                                    Text(basis.rawValue).tag(basis)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 175)
                        }

                        HStack(spacing: 16) {
                            pensionStepper(
                                title: "Employee",
                                bps: $state.pensionEeBps
                            )
                            Divider().frame(height: 28)
                            pensionStepper(
                                title: "Employer",
                                bps: $state.pensionErBps
                            )
                        }
                        .padding(10)
                        .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
    }

    private func pensionStepper(title: String, bps: Binding<Int64>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.secondaryInk)
                Text(MoneyFormat.bpsPercent(bps.wrappedValue))
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.primaryInk)
            }
            Spacer()
            Stepper(
                "",
                value: Binding<Int>(
                    get: { Int(bps.wrappedValue) },
                    set: { bps.wrappedValue = Int64($0) }
                ),
                in: 0...2500,
                step: 50
            )
            .labelsHidden()
            .accessibilityLabel("\(title) pension contribution percentage")
        }
    }

    // MARK: Right Column — Hero Net Pay, Pay-Split Bar & Swiss Ledgers

    @ViewBuilder
    private var calculatorResultsColumn: some View {
        if let result = state.latestValidResult {
            VStack(spacing: 16) {
                // Hero Net Take-Home Card
                SwissCard(padding: 22) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("NET TAKE-HOME PAY • \(state.frequency.label.uppercased())")
                                    .font(.system(size: 11, weight: .semibold))
                                    .tracking(0.8)
                                    .foregroundStyle(Theme.secondaryInk)

                                Text(MoneyFormat.gbp(result.netPayPence))
                                    .font(.system(size: 34, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.emeraldText)
                                    .contentTransition(.numericText())
                            }

                            Spacer()

                            VStack(alignment: .trailing, spacing: 6) {
                                StatusPill(
                                    icon: "checkmark.circle.fill",
                                    text: "\(takeHomePercent(result)) take-home",
                                    foreground: Theme.emeraldText,
                                    background: Theme.emeraldSoft
                                )
                                Text("\(state.frequency.periodUnitName) \(state.periodNumber) • \(state.taxCodeText.uppercased()) • Cat \(state.niCategory.letter)")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Theme.secondaryInk)
                            }
                        }

                        if result.taxCapped {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Theme.refinedGold)
                                    .accessibilityHidden(true)
                                Text("50% regulatory override cap applied — PAYE income tax is capped at half of period taxable pay.")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Theme.primaryInk)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.refinedGoldSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }

                        Divider().background(Theme.hairlineDivider)

                        // 3 Swiss KPI Summary Columns
                        HStack(spacing: 0) {
                            kpiCell(
                                label: "Gross Pay",
                                value: MoneyFormat.gbp(result.grossPayPence),
                                accent: Theme.primaryInk
                            )
                            Divider().frame(height: 32)
                            kpiCell(
                                label: "Total Deductions",
                                value: "-\(MoneyFormat.gbp(result.totalDeductionsPence))",
                                accent: Theme.royalBlue
                            )
                            Divider().frame(height: 32)
                            kpiCell(
                                label: "Total Employer Cost",
                                value: MoneyFormat.gbp(result.totalEmployerCostPence),
                                accent: Theme.primaryInk
                            )
                        }
                    }
                }

                // Proportional Horizontal Pay-Split Bar Card
                PaySplitBarCard(result: result)

                // Employee Deductions Ledger Card
                SwissCard(padding: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionEyebrow(title: "Employee Deductions Ledger", trailing: "GBP")

                        VStack(spacing: 0) {
                            ledgerRow(
                                label: "Gross Pay",
                                detail: state.pensionScheme == .netPay
                                    ? "Taxable pay after Net-Pay pension: \(MoneyFormat.gbp(result.taxablePayPence))"
                                    : "Full gross pay subject to PAYE & Class 1 NI",
                                value: MoneyFormat.gbp(result.grossPayPence),
                                valueColor: Theme.primaryInk
                            )
                            Divider().background(Theme.hairlineDivider)

                            ledgerRow(
                                label: "PAYE Income Tax",
                                detail: "\(result.parsedTaxCode.region.badgeLabel) • \(result.parsedTaxCode.w1m1 ? "W1/M1 non-cumulative" : "Cumulative")",
                                value: result.payeTaxPence > 0 ? "-\(MoneyFormat.gbp(result.payeTaxPence))" : MoneyFormat.gbp(result.payeTaxPence),
                                valueColor: result.payeTaxPence < 0 ? Theme.emeraldText : Theme.primaryInk
                            )
                            Divider().background(Theme.hairlineDivider)

                            ledgerRow(
                                label: "Employee National Insurance",
                                detail: "Category \(state.niCategory.letter)\(state.directorAnnual ? " • Director Annual (AN)" : "")",
                                value: "-\(MoneyFormat.gbp(result.employeeNiPence))",
                                valueColor: Theme.primaryInk
                            )

                            if state.studentLoan != .none || result.studentLoanPence > 0 {
                                Divider().background(Theme.hairlineDivider)
                                ledgerRow(
                                    label: "Student Loan (\(state.studentLoan.label))",
                                    detail: "9% above \(MoneyFormat.gbp(state.studentLoan.thresholdPence(for: state.frequency))) • floored to £1",
                                    value: "-\(MoneyFormat.gbp(result.studentLoanPence))",
                                    valueColor: Theme.primaryInk
                                )
                            }

                            if state.postgradLoan || result.postgradLoanPence > 0 {
                                Divider().background(Theme.hairlineDivider)
                                ledgerRow(
                                    label: "Postgraduate Loan",
                                    detail: "6% above \(MoneyFormat.gbp(Rates2026.postgradLoanThreshold(for: state.frequency))) • floored to £1",
                                    value: "-\(MoneyFormat.gbp(result.postgradLoanPence))",
                                    valueColor: Theme.primaryInk
                                )
                            }

                            if state.pensionScheme != .none {
                                Divider().background(Theme.hairlineDivider)
                                let pensionDetail: String = {
                                    switch state.pensionScheme {
                                    case .reliefAtSource:
                                        return "Relief at Source (\(MoneyFormat.bpsPercent(state.pensionEeBps)) on \(MoneyFormat.gbp(result.pensionQualifyingPence))) • +\(MoneyFormat.gbp(result.pensionReliefPence)) HMRC relief"
                                    case .netPay:
                                        return "Net Pay (\(MoneyFormat.bpsPercent(state.pensionEeBps)) on \(MoneyFormat.gbp(result.pensionQualifyingPence))) • deducted pre-tax"
                                    case .none:
                                        return ""
                                    }
                                }()
                                ledgerRow(
                                    label: "Workplace Pension (Employee)",
                                    detail: pensionDetail,
                                    value: "-\(MoneyFormat.gbp(result.pensionEeCashPence))",
                                    valueColor: Theme.primaryInk
                                )
                            }

                            Divider()
                                .padding(.top, 4)

                            HStack {
                                Text("Net Take-Home Pay")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.primaryInk)
                                Spacer()
                                Text(MoneyFormat.gbp(result.netPayPence))
                                    .font(.system(size: 16, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(Theme.emeraldText)
                            }
                            .padding(.top, 10)
                        }
                    }
                }

                // Employer Cost Card
                SwissCard(padding: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionEyebrow(title: "Employer Cost Breakdown", trailing: "2026–27")

                        VStack(spacing: 0) {
                            ledgerRow(
                                label: "Gross Salary",
                                detail: nil,
                                value: MoneyFormat.gbp(result.grossPayPence),
                                valueColor: Theme.primaryInk
                            )
                            Divider().background(Theme.hairlineDivider)
                            ledgerRow(
                                label: "Employer Class 1 NI",
                                detail: "Category \(state.niCategory.letter) • 15% above Secondary Threshold",
                                value: MoneyFormat.gbp(result.employerNiPence),
                                valueColor: Theme.primaryInk
                            )
                            if state.pensionScheme != .none {
                                Divider().background(Theme.hairlineDivider)
                                ledgerRow(
                                    label: "Employer Pension Contribution",
                                    detail: "\(MoneyFormat.bpsPercent(state.pensionErBps)) on \(MoneyFormat.gbp(result.pensionQualifyingPence))",
                                    value: MoneyFormat.gbp(result.pensionErPence),
                                    valueColor: Theme.primaryInk
                                )
                            }
                            Divider().padding(.top, 4)
                            HStack {
                                Text("Total Employer Cost")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.primaryInk)
                                Spacer()
                                Text(MoneyFormat.gbp(result.totalEmployerCostPence))
                                    .font(.system(size: 16, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(Theme.royalBlue)
                            }
                            .padding(.top, 10)
                        }

                        HStack(spacing: 10) {
                            Spacer()
                            Button {
                                state.selectedSection = .rtiXml
                            } label: {
                                Label("Inspect RTI XML", systemImage: "chevron.left.forwardslash.chevron.right")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .buttonStyle(.bordered)

                            Button {
                                state.selectedSection = .payslip
                            } label: {
                                Label("Preview Payslip & PDF", systemImage: "doc.richtext")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.royalBlue)
                        }
                        .padding(.top, 6)
                    }
                }
            }
        } else {
            SwissCard(padding: 28) {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 28, weight: .medium))
                        .foregroundStyle(Theme.destructive)
                    Text("Check Input Fields")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.primaryInk)
                    Text(state.grossValidationError ?? state.taxCodeError ?? "Enter a valid Gross Pay and UK Tax Code to calculate this payslip.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondaryInk)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            }
        }
    }

    private func takeHomePercent(_ result: PayslipResult) -> String {
        guard result.grossPayPence > 0 else { return "0.0%" }
        let tenths = (result.netPayPence * 1000 + result.grossPayPence / 2) / result.grossPayPence
        return "\(tenths / 10).\(abs(tenths % 10))%"
    }

    private func kpiCell(label: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.secondaryInk)
            Text(value)
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
    }

    private func ledgerRow(label: String, detail: String?, value: String, valueColor: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.primaryInk)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryInk)
                }
            }
            Spacer(minLength: 12)
            Text(value)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(valueColor)
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Pay Distribution Segmented Bar (Accessible, Never Color-Only)

private struct PaySplitBarCard: View {
    let result: PayslipResult
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Segment: Identifiable {
        let id: String
        let label: String
        let pence: Int64
        let color: Color
    }

    private var segments: [Segment] {
        let loans = result.studentLoanPence + result.postgradLoanPence
        var list: [Segment] = [
            Segment(id: "net", label: "Net Pay", pence: max(0, result.netPayPence), color: Theme.segNet),
            Segment(id: "tax", label: "Income Tax", pence: max(0, result.payeTaxPence), color: Theme.segTax),
            Segment(id: "ni", label: "Employee NI", pence: max(0, result.employeeNiPence), color: Theme.segNi),
        ]
        if loans > 0 {
            list.append(Segment(id: "loan", label: "Student / PG Loan", pence: loans, color: Theme.segLoan))
        }
        if result.pensionEeCashPence > 0 {
            list.append(Segment(id: "pen", label: "Pension (EE)", pence: result.pensionEeCashPence, color: Theme.segPension))
        }
        return list
    }

    private var totalForScale: Int64 {
        max(1, segments.reduce(0) { $0 + $1.pence })
    }

    var body: some View {
        SwissCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                SectionEyebrow(title: "Gross Pay Allocation", trailing: MoneyFormat.gbp(result.grossPayPence))

                // Segmented Horizontal Bar
                GeometryReader { geo in
                    let active = segments.filter { $0.pence > 0 }
                    let gapCount = max(0, active.count - 1)
                    let usableWidth = max(0, geo.size.width - CGFloat(gapCount) * 3)

                    HStack(spacing: 3) {
                        ForEach(active) { seg in
                            let frac = CGFloat(seg.pence) / CGFloat(totalForScale)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(seg.color)
                                .frame(width: max(4, usableWidth * frac))
                        }
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: result.netPayPence)
                }
                .frame(height: 14)
                .accessibilityHidden(true)

                // Accessible Text + Swatch Legend Grid
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 145), spacing: 12)],
                    alignment: .leading,
                    spacing: 10
                ) {
                    ForEach(segments) { seg in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(seg.color)
                                .frame(width: 10, height: 10)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(seg.label)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Theme.secondaryInk)
                                HStack(spacing: 5) {
                                    Text(MoneyFormat.gbp(seg.pence))
                                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(Theme.primaryInk)
                                    Text("(\(percentString(seg.pence)))")
                                        .font(.system(size: 11).monospacedDigit())
                                        .foregroundStyle(Theme.tertiaryInk)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func percentString(_ pence: Int64) -> String {
        guard result.grossPayPence > 0 else { return "0.0%" }
        let tenths = (pence * 1000 + result.grossPayPence / 2) / result.grossPayPence
        return "\(tenths / 10).\(abs(tenths % 10))%"
    }
}

// MARK: - View 2: Employees & HMRC Import

struct EmployeesView: View {
    @ObservedObject var state: PayrollAppState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Top Action Bar
            HStack(spacing: 10) {
                Button {
                    state.openHmrcDatabasePanel()
                } label: {
                    Label("Open HMRC sqlite3.db…", systemImage: "folder.badge.plus")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.royalBlue)

                Button {
                    state.loadDefaultHmrcDatabase()
                } label: {
                    Label("Load Default ~/HMRC/…", systemImage: "arrow.down.doc")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)

                Button {
                    state.loadSampleCompany()
                } label: {
                    Label("Load Sample Company", systemImage: "building.2")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)

                Spacer()

                StatusPill(
                    icon: "lock.shield.fill",
                    text: "Read-Only Import",
                    foreground: Theme.emeraldText,
                    background: Theme.emeraldSoft
                )
            }

            // Status / Error Banner
            if let err = state.importErrorMessage {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.destructive)
                        .accessibilityHidden(true)
                    Text(err)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.primaryInk)
                    Spacer()
                    Button {
                        state.importErrorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss import error")
                }
                .padding(12)
                .background(Theme.destructiveSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if let info = state.importBannerMessage {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.emeraldText)
                        .accessibilityHidden(true)
                    Text(info)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.primaryInk)
                    Spacer()
                }
                .padding(11)
                .background(Theme.emeraldSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if let snapshot = state.snapshot {
                // Employer Summary Banner
                if let emp = snapshot.employers.first {
                    employerBanner(emp, snapshot: snapshot)
                }

                // Search + Table Card
                SwissCard(padding: 0) {
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.secondaryInk)
                                .accessibilityHidden(true)
                            TextField("Filter by name, payroll ID, tax code, NI letter…", text: $state.searchQuery)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                            if !state.searchQuery.isEmpty {
                                Button {
                                    state.searchQuery = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(Theme.tertiaryInk)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Clear search")
                            }
                            Spacer()
                            Text("\(state.filteredEmployees.count) of \(snapshot.employees.count) employees")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(Theme.secondaryInk)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)

                        Divider().background(Theme.hairlineDivider)

                        if state.filteredEmployees.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "person.slash")
                                    .font(.system(size: 24))
                                    .foregroundStyle(Theme.tertiaryInk)
                                Text(snapshot.employees.isEmpty ? "No employees in this database yet" : "No employees match \"\(state.searchQuery)\"")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Theme.secondaryInk)
                            }
                            .frame(maxWidth: .infinity, minHeight: 220)
                        } else {
                            Table(state.filteredEmployees, selection: $state.selectedEmployeeTableId) {
                                TableColumn("Employee") { emp in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(emp.fullName)
                                            .font(.system(size: 13, weight: .medium))
                                        if !emp.nino.isEmpty {
                                            Text(emp.nino)
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                                .width(min: 160, ideal: 210)

                                TableColumn("Payroll ID") { emp in
                                    Text(emp.payrollId.isEmpty ? "—" : emp.payrollId)
                                        .font(.system(size: 12, design: .monospaced))
                                }
                                .width(min: 76, ideal: 92)

                                TableColumn("Tax Code") { emp in
                                    HStack(spacing: 4) {
                                        Text(emp.taxCode)
                                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                                        if emp.w1m1 {
                                            Text("W1")
                                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(Theme.refinedGold)
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(Theme.refinedGoldSoft, in: Capsule())
                                        }
                                    }
                                }
                                .width(min: 86, ideal: 102)

                                TableColumn("NI Cat") { emp in
                                    Text(emp.niLetter)
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                }
                                .width(min: 50, ideal: 60)

                                TableColumn("YTD Pay") { emp in
                                    Text(MoneyFormat.gbp(emp.ytdPayPence))
                                        .font(.system(size: 12).monospacedDigit())
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                }
                                .width(min: 95, ideal: 112)

                                TableColumn("YTD Tax") { emp in
                                    Text(MoneyFormat.gbp(emp.ytdTaxPence))
                                        .font(.system(size: 12).monospacedDigit())
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                }
                                .width(min: 90, ideal: 108)

                                TableColumn("YTD EE NI") { emp in
                                    Text(MoneyFormat.gbp(emp.ytdEeNiPence))
                                        .font(.system(size: 12).monospacedDigit())
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                }
                                .width(min: 90, ideal: 108)
                            }
                            .frame(minHeight: 260)
                        }
                    }
                }

                // Selected Employee Action Footer
                if let selected = state.selectedTableEmployee {
                    SwissCard(padding: 16) {
                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text(selected.fullName)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Theme.primaryInk)
                                    Text(selected.payrollId)
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .foregroundStyle(Theme.secondaryInk)
                                    if selected.parsedStudentLoan != .none {
                                        StatusPill(
                                            icon: "graduationcap.fill",
                                            text: selected.parsedStudentLoan.label,
                                            foreground: Theme.refinedGold,
                                            background: Theme.refinedGoldSoft
                                        )
                                    }
                                    if selected.isDirector {
                                        StatusPill(
                                            icon: "briefcase.fill",
                                            text: "Director",
                                            foreground: Theme.royalBlue,
                                            background: Theme.royalBlueSoft
                                        )
                                    }
                                }
                                Text("YTD Pay \(MoneyFormat.gbp(selected.ytdPayPence)) • YTD Tax \(MoneyFormat.gbp(selected.ytdTaxPence)) • YTD EE NI \(MoneyFormat.gbp(selected.ytdEeNiPence)) • YTD ER NI \(MoneyFormat.gbp(selected.ytdErNiPence))")
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(Theme.secondaryInk)
                            }

                            Spacer()

                            Button {
                                state.loadEmployeeIntoCalculator(selected, navigateTo: .calculator)
                            } label: {
                                Label("Open in Calculator", systemImage: "sterlingsign.circle")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.royalBlue)

                            Button {
                                state.loadEmployeeIntoCalculator(selected, navigateTo: .payslip)
                            } label: {
                                Label("Preview Payslip", systemImage: "doc.richtext")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            } else {
                // Clean Swiss Empty State
                SwissCard(padding: 40) {
                    VStack(spacing: 16) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 36, weight: .regular))
                            .foregroundStyle(Theme.royalBlue)
                            .accessibilityHidden(true)

                        VStack(spacing: 6) {
                            Text("Import Your HMRC Basic PAYE Tools Database")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.primaryInk)
                            Text("Opens sqlite3.db strictly read-only (SQLITE_OPEN_READONLY + PRAGMA query_only). Your original HMRC files are never altered.")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.secondaryInk)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 480)
                        }

                        HStack(spacing: 12) {
                            Button {
                                state.openHmrcDatabasePanel()
                            } label: {
                                Label("Open HMRC sqlite3.db…", systemImage: "folder")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.royalBlue)

                            Button {
                                state.loadSampleCompany()
                            } label: {
                                Label("Load Sample Company (3 Employees)", systemImage: "person.3")
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }
                Spacer()
            }
        }
        .padding(24)
    }

    private func employerBanner(_ emp: ImportedEmployer, snapshot: PayrollSnapshot) -> some View {
        SwissCard(padding: 16) {
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(emp.name.isEmpty ? "Employer" : emp.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.primaryInk)
                        if snapshot.isSampleData {
                            StatusPill(
                                icon: "sparkles",
                                text: "Sample Company",
                                foreground: Theme.refinedGold,
                                background: Theme.refinedGoldSoft
                            )
                        }
                    }
                    if !emp.formattedAddress.isEmpty {
                        Text(emp.formattedAddress)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondaryInk)
                    }
                }

                Spacer()

                HStack(spacing: 20) {
                    metaDatum(label: "PAYE REF", value: emp.payeRef.isEmpty ? "—" : emp.payeRef, mono: true)
                    Divider().frame(height: 28)
                    metaDatum(label: "ACCOUNTS OFFICE", value: emp.accountsOfficeRef.isEmpty ? "—" : emp.accountsOfficeRef, mono: true)
                    Divider().frame(height: 28)
                    metaDatum(label: "POSTCODE", value: emp.postcode.isEmpty ? "—" : emp.postcode, mono: true)
                }
            }
        }
    }

    private func metaDatum(label: String, value: String, mono: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Theme.tertiaryInk)
            Text(value)
                .font(mono ? .system(size: 12, weight: .semibold, design: .monospaced) : .system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.primaryInk)
        }
    }
}

// MARK: - View 3: Payslip Preview & PDF

struct PayslipPreviewView: View {
    @ObservedObject var state: PayrollAppState

    var body: some View {
        VStack(spacing: 0) {
            // Action Bar
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Print-Ready UK Payslip")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.primaryInk)
                    Text("\(state.employee.fullName) • \(state.frequency.periodUnitName) \(state.periodNumber) • Tax Year \(TaxYear2026.label)")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryInk)
                }

                Spacer()

                if let pdfStatus = state.pdfStatusMessage {
                    StatusPill(
                        icon: "checkmark.circle.fill",
                        text: pdfStatus,
                        foreground: Theme.emeraldText,
                        background: Theme.emeraldSoft
                    )
                }

                Button {
                    state.selectedSection = .calculator
                } label: {
                    Label("Edit Figures", systemImage: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)

                Button {
                    state.printPayslip()
                } label: {
                    Label("Print…", systemImage: "printer")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .disabled(state.latestValidResult == nil)

                Button {
                    state.exportPayslipPdf()
                } label: {
                    Label("Export PDF…", systemImage: "arrow.down.doc.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.royalBlue)
                .disabled(state.latestValidResult == nil)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(Theme.cardBackground)

            Divider().background(Theme.hairlineDivider)

            ScrollView {
                if let result = state.latestValidResult {
                    PayslipPaperSheet(
                        employer: state.employer,
                        employee: state.employee,
                        input: state.currentPayslipInput,
                        result: result,
                        forPrintOrPdf: false
                    )
                    .frame(maxWidth: 740)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.black.opacity(0.10), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.10), radius: 18, x: 0, y: 8)
                    .padding(28)
                    .frame(maxWidth: .infinity)
                } else {
                    Text("Fix calculator inputs to preview this payslip.")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.secondaryInk)
                        .padding(48)
                }
            }
        }
    }
}

/// Crisp white print-ready UK Payslip paper sheet (rendered identically on screen, PDF export, and Print).
struct PayslipPaperSheet: View {
    let employer: FpsEmployerInfo
    let employee: FpsEmployeeInfo
    let input: PayslipInput
    let result: PayslipResult
    let forPrintOrPdf: Bool

    private let inkPrimary = Color(red: 0.06, green: 0.09, blue: 0.16)   // #0F172A
    private let inkSecondary = Color(red: 0.28, green: 0.33, blue: 0.41) // #475569
    private let inkMuted = Color(red: 0.40, green: 0.45, blue: 0.55)     // #64748B
    private let ruleColor = Color(red: 0.89, green: 0.91, blue: 0.94)    // #E2E8F0
    private let softTint = Color(red: 0.97, green: 0.98, blue: 0.99)     // #F8FAFC
    private let accentBlue = Color(red: 0.12, green: 0.23, blue: 0.54)   // #1E3A8A
    private let accentEmerald = Color(red: 0.02, green: 0.47, blue: 0.34)// #047857

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Top Navy Swiss Rule
            Rectangle()
                .fill(inkPrimary)
                .frame(height: 4)

            // Employer Header
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(employer.employerName)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(inkPrimary)
                    if !employer.addressLine.isEmpty {
                        Text(employer.addressLine)
                            .font(.system(size: 11))
                            .foregroundStyle(inkSecondary)
                    }
                    Text("PAYE Ref: \(employer.payeReference)  •  AO Ref: \(employer.accountsOfficeRef)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(inkMuted)
                        .padding(.top, 2)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text("PAYSLIP")
                        .font(.system(size: 13, weight: .bold))
                        .tracking(2.0)
                        .foregroundStyle(accentBlue)
                    Text("Tax Year \(TaxYear2026.label)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(inkPrimary)
                    Text("\(input.frequency.periodUnitName) \(input.periodNumber) • Pay Date \(employee.paymentDate)")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(inkSecondary)
                }
            }

            // Employee Identity Strip
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    paperMetaCell("EMPLOYEE", employee.fullName, mono: false)
                    paperMetaCell("PAYROLL ID", employee.payrollId, mono: true)
                    paperMetaCell("NI NUMBER", employee.nino.isEmpty ? "—" : employee.nino, mono: true)
                    paperMetaCell("TAX CODE", "\(input.taxCode)\(input.w1m1 ? " W1/M1" : "")", mono: true)
                    paperMetaCell("NI CAT", input.niCategory.letter, mono: true)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
            }
            .background(softTint)
            .overlay(Rectangle().strokeBorder(ruleColor, lineWidth: 1))

            // Two-Column Payments & Deductions Ledger
            HStack(alignment: .top, spacing: 18) {
                // Payments Column
                VStack(alignment: .leading, spacing: 0) {
                    paperSectionBar("PAYMENTS", trailing: "GBP")
                    paperLedgerLine("Basic Salary / Gross Pay", MoneyFormat.gbp(result.grossPayPence))
                    if input.pensionScheme == .reliefAtSource && result.pensionReliefPence > 0 {
                        paperSubNote("Includes £\(MoneyFormat.rtiDecimal(result.pensionReliefPence)) HMRC basic-rate pension relief added directly to pension pot")
                    }
                    Spacer(minLength: 16)
                    Divider().background(ruleColor)
                    paperTotalLine("Total Gross Pay", MoneyFormat.gbp(result.grossPayPence), boldColor: inkPrimary)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)

                // Deductions Column
                VStack(alignment: .leading, spacing: 0) {
                    paperSectionBar("DEDUCTIONS", trailing: "GBP")
                    paperLedgerLine("PAYE Income Tax", MoneyFormat.gbp(result.payeTaxPence))
                    paperLedgerLine("Employee National Insurance", MoneyFormat.gbp(result.employeeNiPence))
                    if result.studentLoanPence > 0 {
                        paperLedgerLine("Student Loan (\(input.studentLoan.label))", MoneyFormat.gbp(result.studentLoanPence))
                    }
                    if result.postgradLoanPence > 0 {
                        paperLedgerLine("Postgraduate Loan", MoneyFormat.gbp(result.postgradLoanPence))
                    }
                    if result.pensionEeCashPence > 0 {
                        paperLedgerLine("Employee Pension", MoneyFormat.gbp(result.pensionEeCashPence))
                    }
                    Spacer(minLength: 16)
                    Divider().background(ruleColor)
                    paperTotalLine("Total Deductions", MoneyFormat.gbp(result.totalDeductionsPence), boldColor: accentBlue)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(minHeight: 190)

            // Prominent Net Pay Box
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("NET PAY")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.4)
                        .foregroundStyle(inkSecondary)
                    Text("Paid by BACS • \(input.frequency.label) Period \(input.periodNumber)")
                        .font(.system(size: 11))
                        .foregroundStyle(inkMuted)
                }
                Spacer()
                Text(MoneyFormat.gbp(result.netPayPence))
                    .font(.system(size: 28, weight: .bold).monospacedDigit())
                    .foregroundStyle(accentEmerald)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Color(red: 0.93, green: 0.99, blue: 0.96))
            .overlay(
                Rectangle()
                    .strokeBorder(accentEmerald.opacity(0.35), lineWidth: 1)
            )

            // Year-to-Date & Employer Contributions Summary
            VStack(alignment: .leading, spacing: 8) {
                paperSectionBar("YEAR-TO-DATE & EMPLOYER SUMMARY", trailing: "CUMULATIVE")

                HStack(spacing: 0) {
                    paperMetaCell("TAXABLE PAY YTD", MoneyFormat.gbp(input.ytdTaxablePayPence + result.taxablePayPence), mono: false, tabular: true)
                    paperMetaCell("TAX PAID YTD", MoneyFormat.gbp(input.ytdTaxPaidPence + result.payeTaxPence), mono: false, tabular: true)
                    paperMetaCell("EE NI YTD", MoneyFormat.gbp(input.ytdEeNiPence + result.employeeNiPence), mono: false, tabular: true)
                    paperMetaCell("EMPLOYER NI (PD)", MoneyFormat.gbp(result.employerNiPence), mono: false, tabular: true)
                    paperMetaCell("EMPLOYER PENSION", MoneyFormat.gbp(result.pensionErPence), mono: false, tabular: true)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 10)
                .background(softTint)
                .overlay(Rectangle().strokeBorder(ruleColor, lineWidth: 1))
            }

            // Footer
            HStack {
                Text("Generated locally by Basic PAYE Native • UK Tax Year \(TaxYear2026.label)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(inkMuted)
                Spacer()
                Text("Taxable Pay: \(MoneyFormat.gbp(result.taxablePayPence))")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(inkMuted)
            }
            .padding(.top, 4)
        }
        .padding(forPrintOrPdf ? 28 : 34)
        .background(Color.white)
    }

    private func paperSectionBar(_ title: String, trailing: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(inkPrimary)
            Spacer()
            Text(trailing)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(inkMuted)
        }
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) {
            Rectangle().fill(inkPrimary).frame(height: 1.2)
        }
        .padding(.bottom, 6)
    }

    private func paperMetaCell(_ label: String, _ value: String, mono: Bool, tabular: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(inkMuted)
            Text(value)
                .font(
                    mono
                        ? .system(size: 11.5, weight: .semibold, design: .monospaced)
                        : (tabular ? .system(size: 11.5, weight: .semibold).monospacedDigit() : .system(size: 11.5, weight: .semibold))
                )
                .foregroundStyle(inkPrimary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func paperLedgerLine(_ label: String, _ amount: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(inkPrimary)
            Spacer()
            Text(amount)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(inkPrimary)
        }
        .padding(.vertical, 5)
    }

    private func paperSubNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(inkMuted)
            .padding(.top, 2)
    }

    private func paperTotalLine(_ label: String, _ amount: String, boldColor: Color) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(inkPrimary)
            Spacer()
            Text(amount)
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .foregroundStyle(boldColor)
        }
        .padding(.top, 8)
    }
}

// MARK: - View 4: RTI FPS XML Preview

struct RtiXmlView: View {
    @ObservedObject var state: PayrollAppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let xml = state.generatedFpsXml
        let lines = xml.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let byteCount = xml.utf8.count

        VStack(alignment: .leading, spacing: 16) {
            // Amber Preview Status Banner
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Theme.refinedGold)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Preview only — awaiting Happy Webs 4-digit HMRC Vendor ID & ETS certification")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.primaryInk)
                    Text("Envelope uses VendorID=0000, TEST-PENDING-VENDOR-ID, GatewayTest=1, and omits live credentials.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryInk)
                }

                Spacer()
            }
            .padding(14)
            .background(Theme.refinedGoldSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.refinedGold.opacity(0.35), lineWidth: 1)
            )

            // Action & Metadata Bar
            HStack(spacing: 10) {
                StatusPill(
                    icon: "network",
                    text: "GovTalk v2.0",
                    foreground: Theme.royalBlue,
                    background: Theme.royalBlueSoft
                )
                StatusPill(
                    icon: "doc.text",
                    text: "FPS \(TaxYear2026.fpsSchemaVersion)",
                    foreground: Theme.secondaryInk,
                    background: Theme.subtleSurface
                )
                Text("\(lines.count) lines • \(byteCount) bytes")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.tertiaryInk)

                Spacer()

                Button {
                    state.exportXmlToFile()
                } label: {
                    Label("Export XML…", systemImage: "square.and.arrow.up")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)

                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        state.copyXmlToClipboard()
                    }
                } label: {
                    Label(
                        state.xmlCopiedRecently ? "Copied" : "Copy XML",
                        systemImage: state.xmlCopiedRecently ? "checkmark" : "doc.on.doc"
                    )
                    .font(.system(size: 12, weight: .semibold))
                    .frame(minWidth: 88)
                }
                .buttonStyle(.borderedProminent)
                .tint(state.xmlCopiedRecently ? Theme.emerald : Theme.royalBlue)
            }

            // Line-Numbered Monospace XML Viewer
            SwissCard(padding: 0) {
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                            HStack(alignment: .top, spacing: 14) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(Theme.tertiaryInk)
                                    .frame(width: 34, alignment: .trailing)
                                    .accessibilityHidden(true)

                                Text(highlightedXmlLine(line))
                                    .font(.system(size: 12, design: .monospaced))
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 1)
                        }
                    }
                    .padding(.vertical, 14)
                }
            }
        }
        .padding(24)
    }

    private func highlightedXmlLine(_ line: String) -> AttributedString {
        var attr = AttributedString(line)
        attr.foregroundColor = Theme.primaryInk

        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("<!--") || trimmed.hasPrefix("<?xml") {
            attr.foregroundColor = Theme.tertiaryInk
            return attr
        }

        // Light syntax tinting for XML tags while preserving full legibility & contrast
        var searchStart = line.startIndex
        while let openIdx = line[searchStart...].firstIndex(of: "<"),
              let closeIdx = line[openIdx...].firstIndex(of: ">")
        {
            let tagEnd = line.index(after: closeIdx)
            if let attrRange = Range(openIdx..<tagEnd, in: attr) {
                attr[attrRange].foregroundColor = Theme.royalBlue
            }
            searchStart = tagEnd
        }
        return attr
    }
}

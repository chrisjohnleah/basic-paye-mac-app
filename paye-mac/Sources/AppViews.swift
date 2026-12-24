import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Navigation Destination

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

// MARK: - Shared App State

@MainActor
final class PayrollAppState: ObservableObject {
    @Published var selectedSection: AppSection = .calculator
    @Published var columnVisibility: NavigationSplitViewVisibility = .all

    // Employer & Employee Context
    @Published var employer = FpsEmployerInfo()
    @Published var employee = FpsEmployeeInfo()
    @Published var loadedEmployeeId: Int64?

    // Calculator Inputs (HMRC 2026-27 £3,500/mo worked example by default)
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

    // Optional YTD Carry-Forward
    @Published var ytdTaxablePayPence: Int64 = 0
    @Published var ytdTaxPaidPence: Int64 = 0
    @Published var ytdNiPayPence: Int64 = 0
    @Published var ytdEeNiPence: Int64 = 0
    @Published var ytdErNiPence: Int64 = 0

    // HMRC Import & Employees Table State
    @Published var snapshot: PayrollSnapshot?
    @Published var searchQuery: String = ""
    @Published var selectedEmployeeTableId: ImportedEmployee.ID?
    @Published var importErrorMessage: String?

    // Transient UI Feedback
    @Published var xmlCopiedRecently: Bool = false

    // MARK: Computed Validation & Live Calculation

    var parsedGrossPence: Int64? {
        guard let p = MoneyFormat.parsePoundsToPence(grossPayText), p >= 0 else { return nil }
        return p
    }

    var grossValidationError: String? {
        parsedGrossPence == nil ? "Enter a valid GBP amount (e.g. 3500.00)." : nil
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
        if let firstEmployer = sample.employers.first {
            employer = firstEmployer.toFpsEmployerInfo()
        }
        selectedEmployeeTableId = sample.employees.first?.id
    }

    func loadDefaultHmrcDatabase() {
        if let path = HmrcImporter.firstExistingDefaultPath() {
            importDatabase(at: path)
        } else {
            importErrorMessage = "No HMRC database found in ~/HMRC/. Choose Open HMRC DB… or load sample data."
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
        } catch {
            importErrorMessage = error.localizedDescription
        }
    }

    func loadEmployeeIntoCalculator(_ emp: ImportedEmployee, navigateTo destination: AppSection = .calculator) {
        loadedEmployeeId = emp.id
        if let matchEmployer = snapshot?.employers.first(where: { $0.id == emp.employerId }) ?? snapshot?.employers.first {
            employer = matchEmployer.toFpsEmployerInfo()
        }
        employee = emp.toFpsEmployeeInfo()
        taxCodeText = emp.taxCode.isEmpty ? "1257L" : emp.taxCode
        w1m1 = emp.w1m1
        niCategory = NiCategory.parse(emp.niLetter) ?? .A
        directorAnnual = emp.isDirector && emp.nicMethod.uppercased() == "AN"
        studentLoan = StudentLoanPlan.parse(emp.studentLoanPlan)
        postgradLoan = emp.postgradLoan
        frequency = emp.payMethod.uppercased().hasPrefix("W") ? .weekly : .monthly
        if emp.ytdPayPence > 0 {
            let estPeriod = max(1, emp.ytdPayPence / 3)
            grossPayText = MoneyFormat.rtiDecimal(estPeriod)
        }
        ytdTaxablePayPence = 0
        ytdTaxPaidPence = 0
        ytdNiPayPence = 0
        ytdEeNiPence = 0
        ytdErNiPence = 0
        periodNumber = 1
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
        panel.nameFieldStringValue = "FPS-2026-27-\(employee.payrollId).xml"
        panel.allowedContentTypes = [.xml]
        if panel.runModal() == .OK, let url = panel.url {
            try? generatedFpsXml.write(to: url, atomically: true, encoding: .utf8)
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
            ytdPayPence: ytdTaxablePayPence + result.grossPayPence,
            ytdTaxPence: ytdTaxPaidPence + result.payeTaxPence,
            ytdEeNiPence: ytdEeNiPence + result.employeeNiPence
        )
        .frame(width: 595, height: 842)
        .environment(\.colorScheme, .light)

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
        }
    }

    func printPayslip() {
        guard let result = latestValidResult else { return }
        let sheet = PayslipPaperView(
            employer: employer,
            employee: employee,
            input: currentPayslipInput,
            result: result,
            ytdPayPence: ytdTaxablePayPence + result.grossPayPence,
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
}

// MARK: - Root Window (Pure Native macOS NavigationSplitView)

struct RootContentView: View {
    @ObservedObject var state: PayrollAppState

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
    }
}

// MARK: - 1. Calculator View (Native Grouped Form + Quiet Right-Hand Statement)

struct CalculatorWorkspaceView: View {
    @ObservedObject var state: PayrollAppState

    var body: some View {
        HSplitView {
            // Left: Native macOS Grouped Form (no custom card wrappers)
            Form {
                Section("Earnings") {
                    LabeledContent("Gross Pay") {
                        HStack(spacing: 4) {
                            Text("£")
                                .foregroundStyle(.secondary)
                            TextField("3500.00", text: $state.grossPayText)
                                .textFieldStyle(.plain)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .frame(width: 110)
                        }
                    }

                    if let err = state.grossValidationError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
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
                            Text("\(state.periodNumber) of \(state.frequency.periodsPerYear)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Tax & National Insurance") {
                    LabeledContent("Tax Code") {
                        TextField("1257L", text: $state.taxCodeText)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 96)
                    }

                    if let err = state.taxCodeError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Toggle("Week 1 / Month 1 (Non-Cumulative)", isOn: $state.w1m1)

                    Picker("NI Category", selection: $state.niCategory) {
                        ForEach(NiCategory.allCases) { cat in
                            Text(cat.rawValue).tag(cat)
                        }
                    }

                    Toggle("Director (Annual NI Method)", isOn: $state.directorAnnual)
                }

                Section("Loans & Workplace Pension") {
                    Picker("Student Loan", selection: $state.studentLoan) {
                        ForEach(StudentLoanPlan.allCases) { plan in
                            Text(plan.label).tag(plan)
                        }
                    }

                    Toggle("Postgraduate Loan (6%)", isOn: $state.postgradLoan)

                    Picker("Pension Scheme", selection: $state.pensionScheme) {
                        ForEach(PensionScheme.allCases) { scheme in
                            Text(scheme.rawValue).tag(scheme)
                        }
                    }

                    if state.pensionScheme != .none {
                        Picker("Pensionable Earnings", selection: $state.pensionBasis) {
                            ForEach(PensionBasis.allCases) { basis in
                                Text(basis.rawValue).tag(basis)
                            }
                        }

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
            }
            .formStyle(.grouped)
            .frame(minWidth: 380, idealWidth: 460)

            // Right: Quiet Swiss Financial Statement Inspector
            StatementInspectorView(state: state)
                .frame(minWidth: 340, idealWidth: 380, maxWidth: 440)
        }
        .navigationTitle("Calculator")
        .navigationSubtitle("\(state.employee.fullName) · \(state.employer.employerName)")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Reset") {
                    state.resetToHmrcExample()
                }
                .help("Reset to the £3,500/month 2026–27 example")

                Button {
                    state.exportPayslipPdf()
                } label: {
                    Label("Export PDF", systemImage: "square.and.arrow.up")
                }
                .disabled(state.latestValidResult == nil)
            }
        }
    }

    private func formatBps(_ bps: Int64) -> String {
        let whole = bps / 100
        let frac = bps % 100
        return frac == 0 ? "\(whole)%" : "\(whole).\(frac / 10)%"
    }
}

private struct StatementInspectorView: View {
    @ObservedObject var state: PayrollAppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let res = state.latestValidResult {
                    // Hero figure — quiet, crisp, zero colored box
                    VStack(alignment: .leading, spacing: 4) {
                        Text("NET TAKE-HOME")
                            .font(.caption)
                            .fontWeight(.medium)
                            .tracking(0.6)
                            .foregroundStyle(.secondary)

                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(MoneyFormat.gbp(res.netPayPence))
                                .font(.system(size: 36, weight: .medium))
                                .monospacedDigit()
                                .tracking(-0.8)
                                .contentTransition(.numericText())

                            Text(state.frequency == .monthly ? "/ month" : "/ week")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 4)

                    Divider()

                    // Employee Statement
                    VStack(spacing: 10) {
                        LedgerRow(label: "Gross Pay", amount: res.grossPayPence)

                        LedgerRow(
                            label: res.taxCapped ? "Income Tax (50% Cap)" : "Income Tax (PAYE)",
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

                    // Quiet footnote for RAS relief when active
                    if state.pensionScheme == .reliefAtSource && res.pensionReliefPence > 0 {
                        Text("Includes \(MoneyFormat.gbp(res.pensionReliefPence)) basic-rate tax relief added by your pension provider (\(MoneyFormat.gbp(res.pensionEeGrossPence)) gross).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Divider()

                    // Employer Cost
                    VStack(alignment: .leading, spacing: 10) {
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

                    Spacer(minLength: 8)

                    HStack(spacing: 10) {
                        Button("Preview Payslip") {
                            state.selectedSection = .payslip
                        }
                        .controlSize(.large)

                        Button("Export PDF…") {
                            state.exportPayslipPdf()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                } else {
                    ContentUnavailableView(
                        "Check Inputs",
                        systemImage: "exclamationmark.triangle",
                        description: Text(state.grossValidationError ?? state.taxCodeError ?? "Enter a valid gross pay and UK tax code.")
                    )
                    .padding(.top, 40)
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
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
                .font(emphasized ? .body.weight(.semibold) : .body)
                .foregroundStyle(muted ? .secondary : .primary)
            Spacer(minLength: 12)
            Text(formatted)
                .font(emphasized ? .body.weight(.semibold) : .body)
                .monospacedDigit()
                .foregroundStyle(muted ? .secondary : .primary)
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

    var body: some View {
        Group {
            if let snapshot = state.snapshot {
                HSplitView {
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

                        if state.filteredEmployees.isEmpty {
                            ContentUnavailableView(
                                "No Employees",
                                systemImage: "person.slash",
                                description: Text(snapshot.employees.isEmpty
                                    ? "This HMRC database has 0 employee records for 2026–27."
                                    : "No employees match \"\(state.searchQuery)\".")
                            )
                        } else {
                            Table(state.filteredEmployees, selection: $state.selectedEmployeeTableId) {
                                TableColumn("Name") { emp in
                                    Text(emp.fullName)
                                        .fontWeight(.medium)
                                }
                                TableColumn("Payroll ID") { emp in
                                    Text(emp.payrollId)
                                        .font(.system(.body, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                .width(min: 80, ideal: 95)

                                TableColumn("Tax Code") { emp in
                                    Text(emp.w1m1 ? "\(emp.taxCode) X" : emp.taxCode)
                                        .font(.system(.body, design: .monospaced))
                                }
                                .width(min: 75, ideal: 90)

                                TableColumn("NI") { emp in
                                    Text(emp.niLetter)
                                        .font(.system(.body, design: .monospaced))
                                }
                                .width(36)

                                TableColumn("YTD Pay") { emp in
                                    Text(MoneyFormat.gbp(emp.ytdPayPence))
                                        .monospacedDigit()
                                }
                                .alignment(.trailing)

                                TableColumn("YTD Tax") { emp in
                                    Text(MoneyFormat.gbp(emp.ytdTaxPence))
                                        .monospacedDigit()
                                }
                                .alignment(.trailing)

                                TableColumn("YTD EE NI") { emp in
                                    Text(MoneyFormat.gbp(emp.ytdEeNiPence))
                                        .monospacedDigit()
                                }
                                .alignment(.trailing)
                            }
                        }
                    }

                    if let selected = state.selectedTableEmployee {
                        EmployeeDetailInspector(employee: selected, state: state)
                            .frame(minWidth: 260, idealWidth: 290, maxWidth: 340)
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

                        Button("Load Sample Company") {
                            state.loadSampleCompany()
                        }
                    }
                }
            }
        }
        .navigationTitle("Employees")
        .navigationSubtitle(state.snapshot.map { "\($0.employees.count) employees · \($0.sourcePath)" } ?? "HMRC Basic PAYE Tools Read-Only Import")
        .searchable(text: $state.searchQuery, prompt: "Filter employees")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    state.openHmrcDatabasePanel()
                } label: {
                    Label("Open HMRC DB", systemImage: "folder")
                }

                Button("Sample Data") {
                    state.loadSampleCompany()
                }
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
                    DetailLine(label: "Tax Code", value: employee.taxCode + (employee.w1m1 ? " (W1/M1)" : ""))
                    DetailLine(label: "NI Category", value: employee.niLetter)
                    DetailLine(label: "Director", value: employee.isDirector ? "Yes (\(employee.nicMethod))" : "No")
                    DetailLine(label: "Student Loan", value: StudentLoanPlan.parse(employee.studentLoanPlan).label)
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

                Divider()

                VStack(spacing: 8) {
                    Button("Open in Calculator") {
                        state.loadEmployeeIntoCalculator(employee, navigateTo: .calculator)
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)

                    Button("Preview Payslip") {
                        state.loadEmployeeIntoCalculator(employee, navigateTo: .payslip)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct DetailLine: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(.body, design: .monospaced))
        }
    }
}

// MARK: - 3. Payslip Preview & PDF (Crisp Paper Sheet on Native Desk Surface)

struct PayslipWorkspaceView: View {
    @ObservedObject var state: PayrollAppState

    var body: some View {
        Group {
            if let result = state.latestValidResult {
                ScrollView([.horizontal, .vertical]) {
                    PayslipPaperView(
                        employer: state.employer,
                        employee: state.employee,
                        input: state.currentPayslipInput,
                        result: result,
                        ytdPayPence: state.ytdTaxablePayPence + result.grossPayPence,
                        ytdTaxPence: state.ytdTaxPaidPence + result.payeTaxPence,
                        ytdEeNiPence: state.ytdEeNiPence + result.employeeNiPence
                    )
                    .frame(width: 595, height: 842)
                    .environment(\.colorScheme, .light)
                    .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
                    .padding(32)
                    .frame(maxWidth: .infinity)
                }
                .background(Color(nsColor: .underPageBackgroundColor))
            } else {
                ContentUnavailableView(
                    "Payslip Unavailable",
                    systemImage: "doc.text",
                    description: Text("Fix the Gross Pay or Tax Code in Calculator to preview and export a payslip.")
                )
            }
        }
        .navigationTitle("Payslip")
        .navigationSubtitle("\(state.employee.fullName) · Period \(state.periodNumber)")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    state.printPayslip()
                } label: {
                    Label("Print", systemImage: "printer")
                }
                .disabled(state.latestValidResult == nil)

                Button {
                    state.exportPayslipPdf()
                } label: {
                    Label("Export PDF", systemImage: "square.and.arrow.up")
                }
                .disabled(state.latestValidResult == nil)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            // Header
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(employer.employerName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.black)
                    Text("PAYE Ref \(employer.taxOfficeNumber)/\(employer.taxOfficeReference)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color(white: 0.4))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("PAYSLIP")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.4)
                        .foregroundStyle(Color(white: 0.45))
                    Text("Tax Year 2026–27 · \(input.frequency == .monthly ? "Month" : "Week") \(input.periodNumber)")
                        .font(.system(size: 11))
                        .foregroundStyle(.black)
                    Text("Pay Date \(employee.paymentDate)")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(white: 0.4))
                }
            }

            Rectangle().fill(Color.black).frame(height: 1.5)

            // Employee metadata grid
            HStack(alignment: .top, spacing: 24) {
                PaperMeta(label: "EMPLOYEE", value: employee.fullName)
                PaperMeta(label: "PAYROLL ID", value: employee.payrollId, mono: true)
                PaperMeta(label: "NI NUMBER", value: employee.nino, mono: true)
                PaperMeta(label: "TAX CODE", value: input.taxCode + (input.w1m1 ? " W1/M1" : ""), mono: true)
                PaperMeta(label: "NI CAT", value: input.niCategory.rawValue, mono: true)
            }

            Rectangle().fill(Color(white: 0.86)).frame(height: 1)

            // Two-column Payments & Deductions
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("PAYMENTS")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(1.0)
                        .foregroundStyle(Color(white: 0.45))

                    PaperRow(label: "Basic Pay", amount: result.grossPayPence)

                    Spacer(minLength: 40)
                    Rectangle().fill(Color(white: 0.86)).frame(height: 1)
                    PaperRow(label: "Total Gross Pay", amount: result.grossPayPence, bold: true)
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 10) {
                    Text("DEDUCTIONS")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(1.0)
                        .foregroundStyle(Color(white: 0.45))

                    PaperRow(label: "Income Tax (PAYE)", amount: result.payeTaxPence)
                    PaperRow(label: "National Insurance", amount: result.employeeNiPence)
                    if result.studentLoanPence > 0 {
                        PaperRow(label: "Student Loan (\(input.studentLoan.label))", amount: result.studentLoanPence)
                    }
                    if result.postgradLoanPence > 0 {
                        PaperRow(label: "Postgraduate Loan", amount: result.postgradLoanPence)
                    }
                    if result.pensionEeCashPence > 0 {
                        PaperRow(label: "Workplace Pension", amount: result.pensionEeCashPence)
                    }

                    Spacer(minLength: 16)
                    Rectangle().fill(Color(white: 0.86)).frame(height: 1)
                    PaperRow(label: "Total Deductions", amount: result.totalDeductionsPence, bold: true)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(height: 220)

            // Net Pay Summary Strip
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("NET PAY")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(1.2)
                        .foregroundStyle(Color(white: 0.45))
                    Text("Paid by bank transfer")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(white: 0.45))
                }
                Spacer()
                Text(MoneyFormat.gbp(result.netPayPence))
                    .font(.system(size: 26, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.black)
            }
            .padding(16)
            .background(Color(white: 0.96))

            // Year to Date & Employer Contributions
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("YEAR TO DATE (2026–27)")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(1.0)
                        .foregroundStyle(Color(white: 0.45))
                    PaperRow(label: "Taxable Pay YTD", amount: ytdPayPence)
                    PaperRow(label: "Income Tax YTD", amount: ytdTaxPence)
                    PaperRow(label: "Employee NI YTD", amount: ytdEeNiPence)
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 8) {
                    Text("EMPLOYER CONTRIBUTIONS")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(1.0)
                        .foregroundStyle(Color(white: 0.45))
                    PaperRow(label: "Employer NI", amount: result.employerNiPence)
                    PaperRow(label: "Employer Pension", amount: result.pensionErPence)
                    PaperRow(label: "Total Employer Cost", amount: result.totalEmployerCostPence, bold: true)
                }
                .frame(maxWidth: .infinity)
            }

            Spacer()

            Text("Generated by Basic PAYE Native · 2026–27 UK PAYE/NI rates")
                .font(.system(size: 9))
                .foregroundStyle(Color(white: 0.55))
        }
        .padding(42)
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
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(Color(white: 0.48))
            Text(value.isEmpty ? "—" : value)
                .font(mono ? .system(size: 11, design: .monospaced) : .system(size: 11, weight: .medium))
                .foregroundStyle(.black)
        }
    }
}

private struct PaperRow: View {
    let label: String
    let amount: Int64
    var bold: Bool = false

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 11, weight: bold ? .semibold : .regular))
                .foregroundStyle(.black)
            Spacer()
            Text(MoneyFormat.gbp(amount))
                .font(.system(size: 11, weight: bold ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(.black)
        }
    }
}

// MARK: - 4. RTI FPS XML View (Full-Bleed Monospace Editor Style)

struct RtiXmlWorkspaceView: View {
    @ObservedObject var state: PayrollAppState

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(state.generatedFpsXml)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .navigationTitle("RTI FPS XML")
        .navigationSubtitle("FullPaymentSubmission-2027-v1-0 · Vendor ID 0000 (Preview)")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    state.copyFpsXmlToPasteboard()
                } label: {
                    Label(state.xmlCopiedRecently ? "Copied" : "Copy XML", systemImage: state.xmlCopiedRecently ? "checkmark" : "doc.on.doc")
                }

                Button {
                    state.exportFpsXmlToFile()
                } label: {
                    Label("Export XML", systemImage: "square.and.arrow.up")
                }
            }
        }
    }
}

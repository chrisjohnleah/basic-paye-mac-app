import AppKit
import Foundation
import SQLite3
import SwiftUI

// MARK: - CLI Entry Point (--self-test headless verification or SwiftUI App launch)

@main
enum BasicPAYENativeEntry {
    static func main() {
        if CommandLine.arguments.contains("--self-test") {
            var suite = PayrollSelfTest()
            let ok = suite.runAll()
            exit(ok ? 0 : 1)
        }
        if CommandLine.arguments.contains("--bench") {
            PayrollBenchmark.runAll()
            exit(0)
        }
        BasicPAYENativeApp.main()
    }
}

// MARK: - Native macOS SwiftUI App

struct BasicPAYENativeApp: App {
    @StateObject private var state = PayrollAppState()

    var body: some Scene {
        WindowGroup("Basic PAYE Native") {
            RootContentView(state: state)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(replacing: .printItem) {
                Button("Print Payslip…") {
                    state.printPayslip()
                }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(state.latestValidResult == nil)

                Button("Export Payslip PDF…") {
                    state.exportPayslipPdf()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(state.latestValidResult == nil)

                Button("Export All Payslips PDF…") {
                    state.exportAllPayslipsPdf()
                }
                .disabled(!state.canBatchExportPayslips)
            }

            CommandGroup(after: .newItem) {
                Button("Open HMRC sqlite3.db (Read-Only)…") {
                    state.openHmrcDatabasePanel()
                }
                .keyboardShortcut("o", modifiers: .command)
            }

            CommandMenu("Navigate") {
                ForEach(AppSection.allCases) { section in
                    Button(section.title) {
                        state.selectedSection = section
                    }
                    .keyboardShortcut(section.shortcutDigit, modifiers: .command)
                }

                Divider()

                Button(state.showInspector ? "Hide Inspector" : "Show Inspector") {
                    state.showInspector.toggle()
                }
                .keyboardShortcut("i", modifiers: [.option, .command])

                Divider()

                Button("Reset to HMRC £3,500 Example") {
                    state.resetToHmrcExample()
                    state.selectedSection = .calculator
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }

        Settings {
            CompanyBrandingView(state: state, isSettingsWindow: true)
                .frame(minWidth: 780, idealWidth: 840, minHeight: 500, idealHeight: 560)
        }
    }
}

// MARK: - Built-In Self-Test Suite (--self-test)

struct PayrollSelfTest {
    private var passed = 0
    private var failed = 0

    private mutating func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        if condition() {
            passed += 1
        } else {
            failed += 1
            fputs("  FAIL: \(message)\n", stderr)
        }
    }

    private mutating func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
        if actual == expected {
            passed += 1
        } else {
            failed += 1
            fputs("  FAIL: \(message) — expected \(expected), got \(actual)\n", stderr)
        }
    }

    mutating func runAll() -> Bool {
        passed = 0
        failed = 0
        print("Basic PAYE Native (2026-27) — Self-Test Suite")
        print("==============================================")

        testTaxCodes()
        testHmrcWorkedExample3500()
        testScotlandSrit6Bands()
        testWalesAndMarriageCodes()
        testCumulativeRefundW1M1And50PctCap()
        testNationalInsuranceAllCategories()
        testDirectorAnnualNi()
        testStudentLoansAndPostgrad()
        testPensionAndNetPay()
        testMoneyFormattingAndParsing()
        testReadOnlyRealHmrcDatabase()
        testReadOnlySyntheticHmrcDatabase()
        testSampleCompany()
        testRtiFpsXmlGeneration()
        testCompanyProfileAndRosterPersistence()

        print("----------------------------------------------")
        print("Result: \(passed) checks passed, \(failed) failed.")
        return failed == 0
    }

    private mutating func testTaxCodes() {
        do {
            checkEqual(try PayrollEngine.parseTaxCode("1257L", w1m1: false), TaxCode(region: .rUK, kind: .standardAllowance(1257), w1m1: false), "parse 1257L")
            checkEqual(try PayrollEngine.parseTaxCode("S1257L", w1m1: false), TaxCode(region: .scotland, kind: .standardAllowance(1257), w1m1: false), "parse S1257L")
            checkEqual(try PayrollEngine.parseTaxCode("C1257L", w1m1: false), TaxCode(region: .wales, kind: .standardAllowance(1257), w1m1: false), "parse C1257L")
            checkEqual(try PayrollEngine.parseTaxCode("1383M", w1m1: false), TaxCode(region: .rUK, kind: .standardAllowance(1383), w1m1: false), "parse 1383M")
            checkEqual(try PayrollEngine.parseTaxCode("1131N", w1m1: false), TaxCode(region: .rUK, kind: .standardAllowance(1131), w1m1: false), "parse 1131N")
            checkEqual(try PayrollEngine.parseTaxCode("BR", w1m1: false), TaxCode(region: .rUK, kind: .flatRate(20), w1m1: false), "parse BR")
            checkEqual(try PayrollEngine.parseTaxCode("D0", w1m1: false), TaxCode(region: .rUK, kind: .flatRate(40), w1m1: false), "parse D0")
            checkEqual(try PayrollEngine.parseTaxCode("D1", w1m1: false), TaxCode(region: .rUK, kind: .flatRate(45), w1m1: false), "parse D1")
            checkEqual(try PayrollEngine.parseTaxCode("SD0", w1m1: false), TaxCode(region: .scotland, kind: .flatRate(21), w1m1: false), "parse SD0")
            checkEqual(try PayrollEngine.parseTaxCode("SD1", w1m1: false), TaxCode(region: .scotland, kind: .flatRate(42), w1m1: false), "parse SD1")
            checkEqual(try PayrollEngine.parseTaxCode("SD2", w1m1: false), TaxCode(region: .scotland, kind: .flatRate(45), w1m1: false), "parse SD2")
            checkEqual(try PayrollEngine.parseTaxCode("SD3", w1m1: false), TaxCode(region: .scotland, kind: .flatRate(48), w1m1: false), "parse SD3")
            checkEqual(try PayrollEngine.parseTaxCode("0T", w1m1: false), TaxCode(region: .rUK, kind: .zeroAllowance, w1m1: false), "parse 0T")
            checkEqual(try PayrollEngine.parseTaxCode("NT", w1m1: false), TaxCode(region: .rUK, kind: .noTax, w1m1: false), "parse NT")
            checkEqual(try PayrollEngine.parseTaxCode("K500", w1m1: false), TaxCode(region: .rUK, kind: .kCode(500), w1m1: false), "parse K500")
            checkEqual(try PayrollEngine.parseTaxCode("1257L W1", w1m1: false).w1m1, true, "parse trailing W1")
        } catch {
            check(false, "unexpected tax code parse error: \(error)")
        }

        var invalidThrew = false
        do {
            _ = try PayrollEngine.parseTaxCode("INVALID", w1m1: false)
        } catch {
            invalidThrew = true
        }
        check(invalidThrew, "invalid tax code throws")
    }

    private mutating func testHmrcWorkedExample3500() {
        do {
            let input = PayslipInput(
                grossPayPence: 350_000,
                frequency: .monthly,
                periodNumber: 1,
                taxCode: "1257L",
                niCategory: .A,
                studentLoan: .plan2,
                postgradLoan: false,
                pensionScheme: .reliefAtSource,
                pensionBasis: .qualifyingEarnings,
                pensionEeBps: 500,
                pensionErBps: 300
            )
            let res = try PayrollEngine.calculatePayslip(input)
            checkEqual(res.payeTaxPence, 49_050, "HMRC £3,500/mo PAYE == £490.50")
            checkEqual(res.employeeNiPence, 19_616, "HMRC £3,500/mo EE NI == £196.16")
            checkEqual(res.employerNiPence, 46_245, "HMRC £3,500/mo ER NI == £462.45")
            checkEqual(res.studentLoanPence, 9_400, "HMRC £3,500/mo Plan 2 == £94.00")
            checkEqual(res.pensionEeCashPence, 11_920, "HMRC £3,500/mo Pension EE cash == £119.20")
            checkEqual(res.pensionReliefPence, 2_980, "HMRC £3,500/mo Pension HMRC relief == £29.80")
            checkEqual(res.pensionErPence, 8_940, "HMRC £3,500/mo Pension ER == £89.40")
            checkEqual(res.netPayPence, 260_014, "HMRC £3,500/mo Net Take-Home == £2,600.14")
            checkEqual(res.totalEmployerCostPence, 405_185, "HMRC £3,500/mo Total Employer Cost == £4,051.85")

            // Full 12-month cumulative invariant
            let code = try PayrollEngine.parseTaxCode("1257L", w1m1: false)
            var ytdPay: Int64 = 0
            var ytdTax: Int64 = 0
            for m in Int64(1)...12 {
                let p = try PayrollEngine.calculatePaye(
                    code: code,
                    frequency: .monthly,
                    periodNumber: m,
                    periodTaxablePayPence: 350_000,
                    ytdTaxablePayPence: ytdPay,
                    ytdTaxPaidPence: ytdTax
                )
                checkEqual(p.taxDuePence, 49_050, "Month \(m) cumulative tax == £490.50")
                ytdPay += 350_000
                ytdTax += p.taxDuePence
            }
            checkEqual(ytdTax, 588_600, "Annual cumulative tax == £5,886.00")
        } catch {
            check(false, "HMRC £3,500 example threw: \(error)")
        }
    }

    private mutating func testScotlandSrit6Bands() {
        do {
            let code = try PayrollEngine.parseTaxCode("S1257L", w1m1: false)
            let res = try PayrollEngine.calculatePaye(
                code: code,
                frequency: .monthly,
                periodNumber: 12,
                periodTaxablePayPence: 14_257_000,
                ytdTaxablePayPence: 0,
                ytdTaxPaidPence: 0
            )
            checkEqual(res.taxDuePence, 5_006_610, "Scotland 6-band SRIT annual £142,570 == £50,066.10")
            checkEqual(res.cappedByRegulatoryLimit, false, "Scotland 6-band SRIT not capped")
        } catch {
            check(false, "Scotland SRIT test threw: \(error)")
        }
    }

    private mutating func testWalesAndMarriageCodes() {
        do {
            let cCode = try PayrollEngine.parseTaxCode("C1257L", w1m1: false)
            let cRes = try PayrollEngine.calculatePaye(code: cCode, frequency: .monthly, periodNumber: 1, periodTaxablePayPence: 350_000, ytdTaxablePayPence: 0, ytdTaxPaidPence: 0)
            checkEqual(cRes.taxDuePence, 49_050, "Wales C1257L £3,500/mo == £490.50")

            let mCode = try PayrollEngine.parseTaxCode("1383M", w1m1: false)
            let mRes = try PayrollEngine.calculatePaye(code: mCode, frequency: .monthly, periodNumber: 1, periodTaxablePayPence: 350_000, ytdTaxablePayPence: 0, ytdTaxPaidPence: 0)
            checkEqual(mRes.taxDuePence, 46_950, "Marriage 1383M £3,500/mo == £469.50")

            let nCode = try PayrollEngine.parseTaxCode("1131N", w1m1: false)
            let nRes = try PayrollEngine.calculatePaye(code: nCode, frequency: .monthly, periodNumber: 1, periodTaxablePayPence: 350_000, ytdTaxablePayPence: 0, ytdTaxPaidPence: 0)
            checkEqual(nRes.taxDuePence, 51_150, "Marriage 1131N £3,500/mo == £511.50")
        } catch {
            check(false, "Wales/Marriage test threw: \(error)")
        }
    }

    private mutating func testCumulativeRefundW1M1And50PctCap() {
        do {
            let cum = try PayrollEngine.parseTaxCode("1257L", w1m1: false)
            let m2 = try PayrollEngine.calculatePaye(code: cum, frequency: .monthly, periodNumber: 2, periodTaxablePayPence: 0, ytdTaxablePayPence: 350_000, ytdTaxPaidPence: 49_050)
            check(m2.taxDuePence < 0, "Cumulative refund on £0 Month 2")

            let w1 = try PayrollEngine.parseTaxCode("1257L", w1m1: true)
            let m2W1 = try PayrollEngine.calculatePaye(code: w1, frequency: .monthly, periodNumber: 2, periodTaxablePayPence: 0, ytdTaxablePayPence: 350_000, ytdTaxPaidPence: 49_050)
            checkEqual(m2W1.taxDuePence, 0, "W1/M1 gives £0 (no refund) on £0 Month 2")

            let k5000 = try PayrollEngine.parseTaxCode("K5000", w1m1: false)
            let kRes = try PayrollEngine.calculatePaye(code: k5000, frequency: .monthly, periodNumber: 1, periodTaxablePayPence: 100_000, ytdTaxablePayPence: 0, ytdTaxPaidPence: 0)
            checkEqual(kRes.cappedByRegulatoryLimit, true, "K5000 triggers 50% cap")
            checkEqual(kRes.taxDuePence, 50_000, "K5000 capped at £500.00")
        } catch {
            check(false, "Cumulative/W1M1/Cap test threw: \(error)")
        }
    }

    private mutating func testNationalInsuranceAllCategories() {
        checkEqual(PayrollEngine.roundNiReg12(5_000), 0, "SSCR reg 12 0.5000p -> 0p")
        checkEqual(PayrollEngine.roundNiReg12(5_001), 1, "SSCR reg 12 0.5001p -> 1p")

        let a = PayrollEngine.calculateNi(category: .A, frequency: .monthly, nicablePayPence: 350_000)
        checkEqual(a.employeeNiPence, 19_616, "NI Cat A EE")
        checkEqual(a.employerNiPence, 46_245, "NI Cat A ER")
        checkEqual(a.atLelPence, 55_900, "NI Cat A AtLEL")
        checkEqual(a.lelToPtPence, 48_900, "NI Cat A LELtoPT")
        checkEqual(a.ptToUelPence, 245_200, "NI Cat A PTtoUEL")

        let m = PayrollEngine.calculateNi(category: .M, frequency: .monthly, nicablePayPence: 350_000)
        checkEqual(m.employeeNiPence, 19_616, "NI Cat M EE")
        checkEqual(m.employerNiPence, 0, "NI Cat M ER below UST")
        checkEqual(PayrollEngine.calculateNi(category: .H, frequency: .monthly, nicablePayPence: 350_000), m, "NI Cat H == M")
        checkEqual(PayrollEngine.calculateNi(category: .V, frequency: .monthly, nicablePayPence: 350_000), m, "NI Cat V == M")

        let mHi = PayrollEngine.calculateNi(category: .M, frequency: .monthly, nicablePayPence: 500_000)
        checkEqual(mHi.employeeNiPence, 26_750, "NI Cat M £5,000 EE")
        checkEqual(mHi.employerNiPence, 12_165, "NI Cat M £5,000 ER above UST")

        checkEqual(PayrollEngine.calculateNi(category: .C, frequency: .monthly, nicablePayPence: 350_000).employeeNiPence, 0, "NI Cat C EE == 0")
        checkEqual(PayrollEngine.calculateNi(category: .B, frequency: .monthly, nicablePayPence: 350_000).employeeNiPence, 4_536, "NI Cat B EE == £45.36")
        checkEqual(PayrollEngine.calculateNi(category: .J, frequency: .monthly, nicablePayPence: 350_000).employeeNiPence, 4_904, "NI Cat J EE == £49.04")
        checkEqual(PayrollEngine.calculateNi(category: .X, frequency: .monthly, nicablePayPence: 350_000).employerNiPence, 0, "NI Cat X ER == 0")

        let wk = PayrollEngine.calculateNi(category: .A, frequency: .weekly, nicablePayPence: 70_000)
        checkEqual(wk.employeeNiPence, 3_664, "Weekly £700 Cat A EE == £36.64")
        checkEqual(wk.employerNiPence, 9_060, "Weekly £700 Cat A ER == £90.60")
    }

    private mutating func testDirectorAnnualNi() {
        let d1 = PayrollEngine.calculateDirectorAnnualNi(category: .A, nicablePayPence: 400_000, ytdNiPayPence: 0, ytdEeNiPence: 0, ytdErNiPence: 0)
        checkEqual(d1.employeeNiPence, 0, "Director M1 EE == 0")
        checkEqual(d1.employerNiPence, 0, "Director M1 ER == 0")

        let d2 = PayrollEngine.calculateDirectorAnnualNi(category: .A, nicablePayPence: 400_000, ytdNiPayPence: 400_000, ytdEeNiPence: 0, ytdErNiPence: 0)
        checkEqual(d2.employeeNiPence, 0, "Director M2 EE == 0")
        checkEqual(d2.employerNiPence, 45_000, "Director M2 ER == £450.00")

        let d3 = PayrollEngine.calculateDirectorAnnualNi(category: .A, nicablePayPence: 600_000, ytdNiPayPence: 800_000, ytdEeNiPence: 0, ytdErNiPence: 45_000)
        checkEqual(d3.employeeNiPence, 11_440, "Director M3 EE == £114.40")
        checkEqual(d3.employerNiPence, 90_000, "Director M3 ER == £900.00")
    }

    private mutating func testStudentLoansAndPostgrad() {
        checkEqual(PayrollEngine.calculateStudentLoan(plan: .plan1, frequency: .monthly, nicablePayPence: 350_000), 11_300, "Plan 1 £3,500/mo == £113")
        checkEqual(PayrollEngine.calculateStudentLoan(plan: .plan2, frequency: .monthly, nicablePayPence: 350_000), 9_400, "Plan 2 £3,500/mo == £94")
        checkEqual(PayrollEngine.calculateStudentLoan(plan: .plan4, frequency: .monthly, nicablePayPence: 350_000), 6_100, "Plan 4 £3,500/mo == £61")
        checkEqual(PayrollEngine.calculateStudentLoan(plan: .plan5, frequency: .monthly, nicablePayPence: 350_000), 12_700, "Plan 5 £3,500/mo == £127")
        checkEqual(PayrollEngine.calculatePostgradLoan(active: true, frequency: .monthly, nicablePayPence: 350_000), 10_500, "Postgrad £3,500/mo == £105")
        checkEqual(PayrollEngine.calculateStudentLoan(plan: .plan2, frequency: .weekly, nicablePayPence: 70_000), 1_200, "Plan 2 £700/wk == £12")
    }

    private mutating func testPensionAndNetPay() {
        do {
            let np = try PayrollEngine.calculatePayslip(
                PayslipInput(
                    grossPayPence: 350_000,
                    frequency: .monthly,
                    periodNumber: 1,
                    taxCode: "1257L",
                    niCategory: .A,
                    studentLoan: .plan2,
                    postgradLoan: false,
                    pensionScheme: .netPay,
                    pensionBasis: .qualifyingEarnings,
                    pensionEeBps: 500,
                    pensionErBps: 300
                )
            )
            checkEqual(np.taxablePayPence, 335_100, "Net Pay taxable pay == £3,351.00")
            checkEqual(np.payeTaxPence, 46_070, "Net Pay tax == £460.70")
            checkEqual(np.employeeNiPence, 19_616, "Net Pay EE NI unchanged")
            checkEqual(np.netPayPence, 260_014, "Net Pay take-home == £2,600.14")
        } catch {
            check(false, "Net Pay pension test threw: \(error)")
        }
    }

    private mutating func testMoneyFormattingAndParsing() {
        checkEqual(MoneyFormat.gbp(350_000), "£3,500.00", "format £3,500.00")
        checkEqual(MoneyFormat.gbp(-12_345), "-£123.45", "format -£123.45")
        checkEqual(MoneyFormat.rtiDecimal(49_050), "490.50", "format RTI decimal 490.50")
        checkEqual(MoneyFormat.parsePoundsToPence("£3,500.50"), 350_050, "parse £3,500.50")
        checkEqual(MoneyFormat.parsePoundsToPence("3500"), 350_000, "parse 3500")
        checkEqual(MoneyFormat.parsePoundsToPence("bad"), nil, "reject invalid money string")
    }

    private mutating func testReadOnlyRealHmrcDatabase() {
        let realPath = "/tmp/bpt-pkg/expanded/uk.gov.hmrc.bptrti.pkg/Payload/Basic PAYE Tools.app/Contents/Helpers/rti.app/Contents/Resources/sqlite3.db"
        guard FileManager.default.fileExists(atPath: realPath) else {
            print("  NOTE: Skipping real HMRC blank DB check (not present at \(realPath))")
            return
        }
        do {
            let before = try Data(contentsOf: URL(fileURLWithPath: realPath))
            let snap = try HmrcImporter.importDatabase(at: realPath)
            let after = try Data(contentsOf: URL(fileURLWithPath: realPath))
            checkEqual(snap.readOnly, true, "Real HMRC DB opened read-only")
            checkEqual(before, after, "Real HMRC DB byte-for-byte untouched")
            check(snap.employers.isEmpty && snap.employees.isEmpty, "Real blank HMRC DB has 0 employers/employees")
        } catch {
            check(false, "Real HMRC DB import failed: \(error)")
        }
    }

    private mutating func testReadOnlySyntheticHmrcDatabase() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("paye-mac-test-\(UUID().uuidString)")
        let dbUrl = tmpDir.appendingPathComponent("sqlite3.db")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        do {
            try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            var db: OpaquePointer?
            guard sqlite3_open(dbUrl.path, &db) == SQLITE_OK, let handle = db else {
                check(false, "Could not create synthetic test DB")
                return
            }
            let stmts = [
                "CREATE TABLE bptrti_employer (id INTEGER PRIMARY KEY, name TEXT NOT NULL, payeref TEXT NOT NULL, accountsofficeref TEXT NOT NULL, sautr TEXT NOT NULL, cotaxref TEXT NOT NULL, econ TEXT NOT NULL, address1 TEXT NOT NULL, address2 TEXT NOT NULL, address3 TEXT NOT NULL, address4 TEXT NOT NULL, postcode TEXT NOT NULL, taxyear INTEGER, employernics INTEGER NOT NULL);",
                "CREATE TABLE employers_r26_employer (employerpcd_ptr_id INTEGER NOT NULL PRIMARY KEY, address1 TEXT NOT NULL, address2 TEXT NOT NULL, address3 TEXT NOT NULL, address4 TEXT NOT NULL, postcode TEXT NOT NULL, employernics INTEGER NOT NULL);",
                "CREATE TABLE bptrti_employee (id INTEGER NOT NULL PRIMARY KEY, employer_id INTEGER NOT NULL, employeetype TEXT NOT NULL);",
                "CREATE TABLE employees_r26_employeepayrolled (employeepayrolledpcd_ptr_id INTEGER PRIMARY KEY, payrollid TEXT NOT NULL, title TEXT NOT NULL, forename TEXT NOT NULL, surname TEXT NOT NULL, taxcode TEXT, taxcodeinuse TEXT NOT NULL, wk1mth1 INTEGER, currentwk1mth1 INTEGER, niletter TEXT, actualdirector INTEGER, nicmethod TEXT, studentloan INTEGER, studentloanplantype TEXT, postgradloan INTEGER, paymethod TEXT, totalpaytodate TEXT NOT NULL, totaltaxtodate TEXT NOT NULL);",
                "CREATE TABLE employee_ytd_data_r26_payeytd (id INTEGER NOT NULL PRIMARY KEY, employee_id INTEGER NOT NULL, totalpayinthisemployment TEXT NOT NULL, totaltaxinthisemployment TEXT NOT NULL);",
                "CREATE TABLE employee_ytd_data_r26_nicytd (id INTEGER NOT NULL PRIMARY KEY, employee_id INTEGER NOT NULL, niletter TEXT NOT NULL, payfornicsytd TEXT NOT NULL, employeescontributionsytd TEXT NOT NULL, employerscontributionsytd TEXT NOT NULL);",
                "CREATE TABLE employee_ytd_data_r26_slytd (id INTEGER NOT NULL PRIMARY KEY, employee_id INTEGER NOT NULL, studentloandeductionytd TEXT NOT NULL, postgradloandeductionytd TEXT NOT NULL, pensioncontribpaidytd TEXT NOT NULL, pensioncontribnotpaidytd TEXT NOT NULL);",
                "INSERT INTO bptrti_employer VALUES (1, 'Acme Engineering Ltd', '120/AB12345', '120PA00012345', '', '1234567890', '', '10 High St', 'Manchester', '', '', 'M1 1AA', 2026, 1);",
                "INSERT INTO employers_r26_employer VALUES (1, '10 High St', 'Manchester', 'Lancashire', '', 'M1 1AA', 1);",
                "INSERT INTO bptrti_employee VALUES (10, 1, 'payrolled');",
                "INSERT INTO employees_r26_employeepayrolled VALUES (10, 'EMP010', 'Ms', 'Jane', 'Doe', '1257L', '1257L', 0, 0, 'A', 0, '', 1, '02', 0, 'M1', '7000.00', '981.00');",
                "INSERT INTO employee_ytd_data_r26_payeytd VALUES (1, 10, '7000.00', '981.00');",
                "INSERT INTO employee_ytd_data_r26_nicytd VALUES (1, 10, 'A', '7000.00', '392.32', '924.90');",
                "INSERT INTO employee_ytd_data_r26_slytd VALUES (1, 10, '188.00', '0.00', '0.00', '238.40');",
            ]
            for sql in stmts {
                checkEqual(sqlite3_exec(handle, sql, nil, nil, nil), SQLITE_OK, "synthetic DB setup SQL")
            }
            sqlite3_close(handle)

            let before = try Data(contentsOf: dbUrl)
            let snap = try HmrcImporter.importDatabase(at: dbUrl.path)
            let after = try Data(contentsOf: dbUrl)

            checkEqual(before, after, "Synthetic HMRC DB untouched after read-only import")
            checkEqual(snap.employers.count, 1, "Synthetic employer count == 1")
            checkEqual(snap.employers.first?.name, "Acme Engineering Ltd", "Synthetic employer name")
            checkEqual(snap.employers.first?.address3, "Lancashire", "Synthetic employer r26 address override")
            checkEqual(snap.employees.count, 1, "Synthetic employee count == 1")
            checkEqual(snap.employees.first?.fullName, "Ms Jane Doe", "Synthetic employee full name")
            checkEqual(snap.employees.first?.ytdPayPence, 700_000, "Synthetic employee YTD pay")
            checkEqual(snap.employees.first?.ytdEeNiPence, 39_232, "Synthetic employee YTD EE NI")
            checkEqual(snap.employees.first?.ytdPensionNotPaidPence, 23_840, "Synthetic employee YTD pension")
        } catch {
            check(false, "Synthetic HMRC DB test failed: \(error)")
        }
    }

    private mutating func testSampleCompany() {
        let sample = SampleCompany.snapshot()
        checkEqual(sample.employers.count, 1, "Sample company has 1 employer")
        checkEqual(sample.employees.count, 3, "Sample company has 3 realistic UK employees")
        checkEqual(sample.employees[1].taxCode, "S1257L", "Sample employee 2 is Scottish SRIT")
        checkEqual(sample.employees[2].niLetter, "M", "Sample employee 3 is Under-21 Cat M")
    }

    private mutating func testRtiFpsXmlGeneration() {
        do {
            let input = PayslipInput(grossPayPence: 350_000, frequency: .monthly, periodNumber: 1, taxCode: "1257L", niCategory: .A, studentLoan: .plan2)
            let result = try PayrollEngine.calculatePayslip(input)
            let employer = FpsEmployerInfo(taxOfficeNumber: "120", taxOfficeReference: "AB12345", accountsOfficeRef: "120PA00012345", employerName: "Smith & Co <UK>")
            let employee = FpsEmployeeInfo(payrollId: "EMP&001", nino: "AB123456C", title: "Mr", forename: "Alex & Co", surname: "O'Connor <Jr>", paymentDate: "2026-04-30")

            let xml = RtiXmlGenerator.renderFpsPreviewXml(employer: employer, employee: employee, input: input, result: result)
            check(xml.contains("<EnvelopeVersion>2.0</EnvelopeVersion>"), "XML has GovTalk 2.0")
            check(xml.contains("<VendorID>0000</VendorID>"), "XML has VendorID 0000")
            check(xml.contains("TEST-PENDING-VENDOR-ID"), "XML has TEST-PENDING-VENDOR-ID")
            check(xml.contains("<RelatedTaxYear>26-27</RelatedTaxYear>"), "XML has RelatedTaxYear 26-27")
            check(xml.contains("<TaxDeductedOrRefunded>490.50</TaxDeductedOrRefunded>"), "XML has PAYE 490.50")
            check(xml.contains("<EmpeeContribnsInPd>196.16</EmpeeContribnsInPd>"), "XML has EE NI 196.16")
            check(xml.contains("<StudentLoanRecovered PlanType=\"02\">94.00</StudentLoanRecovered>"), "XML has Plan 2 94.00")
            check(xml.contains("<Fore>Alex &amp; Co</Fore>"), "XML escapes ampersand")
            check(xml.contains("<Sur>O'Connor &lt;Jr&gt;</Sur>"), "XML escapes angle brackets")
            check(RtiXmlGenerator.validateWellFormed(xml), "XML parses cleanly via XMLParser")
        } catch {
            check(false, "RTI XML test threw: \(error)")
        }
    }

    private mutating func testCompanyProfileAndRosterPersistence() {
        // 1. Accent hex parsing & presets
        for preset in BrandAccentPreset.allCases {
            checkEqual(AccentHexColor.normalizeHex(preset.hex), preset.hex, "Accent preset \(preset.name) normalizes cleanly")
            check(AccentHexColor.parseRGB(preset.hex) != nil, "Accent preset \(preset.name) parses to RGB")
        }
        checkEqual(AccentHexColor.normalizeHex("14532d"), "#14532D", "Hex normalization adds # and uppercases")
        checkEqual(AccentHexColor.parseRGB("#142447")?.red ?? -1, 0x14 / 255.0, "Deep Slate red component")
        checkEqual(AccentHexColor.parseRGB("invalid"), nil, "Invalid accent hex returns nil")
        checkEqual(AccentHexColor.normalizeHex("#12345"), nil, "Short accent hex returns nil")

        // 2. Isolated /tmp persistence directory (never touches ~/Library/Application Support or ~/HMRC)
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("paye-mac-profile-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = CompanyProfileStore(baseDirectory: tmpDir)

        do {
            // CompanyProfile JSON round-trip
            var profile = CompanyProfile(
                companyName: "Northbridge Tooling Ltd",
                payeRef: "120/NT99887",
                accountsOfficeRef: "120PA00099887",
                addressLine1: "42 King Street",
                addressLine2: "Leeds",
                postcode: "LS1 2HL",
                paymentMethodLabel: "Faster Payments (BACS)",
                payslipFooterNote: "Payroll enquiries: payroll@northbridge.example",
                accentHex: BrandAccentPreset.forest.hex,
                logoFilename: nil
            )
            try store.saveProfile(profile)

            let reloadedStore = CompanyProfileStore(baseDirectory: tmpDir)
            let loadedProfile = reloadedStore.loadProfile()
            checkEqual(loadedProfile, profile, "CompanyProfile JSON round-trip exact match")
            checkEqual(loadedProfile.formattedAddress, "42 King Street, Leeds, LS1 2HL", "CompanyProfile formatted address")
            checkEqual(loadedProfile.toFpsEmployerInfo().taxOfficeNumber, "120", "CompanyProfile PAYE office number")
            checkEqual(loadedProfile.toFpsEmployerInfo().taxOfficeReference, "NT99887", "CompanyProfile PAYE reference")

            // Logo import & remove round-trip (minimal valid 1x1 PNG in /tmp)
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 2,
                pixelsHigh: 2,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )!
            let pngData = rep.representation(using: .png, properties: [:])!
            let srcLogoUrl = tmpDir.appendingPathComponent("source-brand.png")
            try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            try pngData.write(to: srcLogoUrl)

            let copiedUrl = try store.importLogo(from: srcLogoUrl, into: &profile)
            checkEqual(profile.logoFilename, "company-logo.png", "Logo filename stored as company-logo.png")
            check(FileManager.default.fileExists(atPath: copiedUrl.path), "Imported logo exists in store directory")
            checkEqual(reloadedStore.loadProfile().logoFilename, "company-logo.png", "Logo filename persisted to profile JSON")
            checkEqual(reloadedStore.loadLogoData(for: profile), pngData, "Imported logo bytes match source PNG")

            // Unsupported format rejected cleanly
            let badFileUrl = tmpDir.appendingPathComponent("notes.txt")
            try Data("hello".utf8).write(to: badFileUrl)
            var rejectedBadLogo = false
            do {
                _ = try store.importLogo(from: badFileUrl, into: &profile)
            } catch {
                rejectedBadLogo = true
            }
            check(rejectedBadLogo, "Unsupported logo extension rejected")

            // Remove logo cleans up file & clears filename
            try store.removeLogo(from: &profile)
            checkEqual(profile.logoFilename, nil, "Removed logo clears logoFilename")
            check(!FileManager.default.fileExists(atPath: copiedUrl.path), "Removed logo file deleted from store")
            checkEqual(reloadedStore.loadLogoData(for: profile), nil, "Removed logo returns nil data")

            // SavedEmployee CRUD + JSON round-trip
            var emp = SavedEmployee(
                fullName: "Ms Hannah Patel",
                payrollId: "EMP042",
                nino: "JK123456A",
                taxCode: "S1257L",
                w1m1: false,
                niCategory: .A,
                directorAnnual: true,
                studentLoan: .plan4,
                postgradLoan: true,
                frequency: .monthly,
                grossPayPence: 480_000,
                pensionScheme: .netPay,
                pensionBasis: .totalPay,
                pensionEeBps: 600,
                pensionErBps: 400,
                ytdTaxablePayPence: 960_000,
                ytdTaxPaidPence: 192_000,
                ytdNiPayPence: 960_000,
                ytdEeNiPence: 45_000,
                ytdErNiPence: 120_000
            )
            let afterSave = try store.save(emp)
            checkEqual(afterSave.count, 1, "Roster count == 1 after save")
            checkEqual(reloadedStore.loadRoster().first, emp, "SavedEmployee JSON round-trip exact match")

            // Update existing SavedEmployee by ID
            emp.grossPayPence = 500_000
            let afterUpdate = try store.save(emp)
            checkEqual(afterUpdate.count, 1, "Roster count remains 1 on update")
            checkEqual(reloadedStore.loadRoster().first?.grossPayPence, 500_000, "Updated grossPayPence persisted")

            // Import from HMRC snapshot merges cleanly
            let afterImport = try store.importFromHmrcSnapshot(SampleCompany.snapshot())
            checkEqual(afterImport.count, 4, "Roster count == 4 after importing 3 sample employees")
            let afterReimport = try store.importFromHmrcSnapshot(SampleCompany.snapshot())
            checkEqual(afterReimport.count, 4, "Re-importing HMRC snapshot merges by payrollId without duplicates")

            // Delete employee by ID
            let afterDelete = try store.delete(id: emp.id)
            checkEqual(afterDelete.count, 3, "Roster count == 3 after delete")
            check(!reloadedStore.loadRoster().contains(where: { $0.id == emp.id }), "Deleted employee removed from disk")

            // SessionSnapshot JSON round-trip
            let firstId = afterDelete.first?.id
            let session = SessionSnapshot(lastPayDate: "2026-06-30", lastPeriodNumber: 3, lastSelectedEmployeeId: firstId)
            try store.saveSession(session)
            checkEqual(reloadedStore.loadSession(), session, "SessionSnapshot JSON round-trip exact match")
        } catch {
            check(false, "CompanyProfileStore persistence test threw: \(error)")
        }
    }
}

// MARK: - Built-In Performance Benchmark Suite (--bench [--dump DIR])

private func benchBindText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String) {
    _ = value.withCString { sqlite3_bind_text(stmt, idx, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
}

enum PayrollBenchmark {
    private static func ms(since start: ContinuousClock.Instant) -> Double {
        let comps = (ContinuousClock.now - start).components
        return Double(comps.seconds) * 1_000.0 + Double(comps.attoseconds) / 1e15
    }

    static func runAll() {
        print("Basic PAYE Native (2026-27) — Performance Benchmark Suite")
        print("=========================================================")

        benchPayrollEngine()
        benchHmrcSqliteImport10k()
        benchRtiXmlRender10k()
        benchXmlSyntaxHighlight1k()

        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--dump"), idx + 1 < args.count {
            writeParityDump(to: args[idx + 1])
        }
    }

    // MARK: Benchmarks

    private static let benchTemplates: [PayslipInput] = [
        PayslipInput(grossPayPence: 350_000, frequency: .monthly, periodNumber: 1, taxCode: "1257L", niCategory: .A, studentLoan: .plan2, pensionScheme: .reliefAtSource),
        PayslipInput(grossPayPence: 550_000, frequency: .monthly, periodNumber: 3, taxCode: "S1257L", ytdTaxablePayPence: 1_100_000, ytdTaxPaidPence: 263_482, niCategory: .A, studentLoan: .plan4, pensionScheme: .netPay),
        PayslipInput(grossPayPence: 260_000, frequency: .monthly, periodNumber: 2, taxCode: "BR", niCategory: .M, studentLoan: .none, pensionScheme: .reliefAtSource),
        PayslipInput(grossPayPence: 420_000, frequency: .monthly, periodNumber: 6, taxCode: "K500", ytdTaxablePayPence: 2_100_000, ytdTaxPaidPence: 550_000, niCategory: .C, studentLoan: .plan2, postgradLoan: true, pensionScheme: .netPay),
        PayslipInput(grossPayPence: 1_200_000, frequency: .monthly, periodNumber: 12, taxCode: "S1257L", niCategory: .A, studentLoan: .plan2, pensionScheme: .reliefAtSource),
        PayslipInput(grossPayPence: 75_000, frequency: .weekly, periodNumber: 14, taxCode: "1257L", w1m1: true, niCategory: .A, studentLoan: .plan2, pensionScheme: .netPay),
        PayslipInput(grossPayPence: 480_000, frequency: .monthly, periodNumber: 4, taxCode: "1257L", niCategory: .A, directorMethod: .annual, ytdNiPayPence: 1_440_000, ytdEeNiPence: 14_640, ytdErNiPence: 141_000, studentLoan: .none, pensionScheme: .reliefAtSource),
        PayslipInput(grossPayPence: 310_000, frequency: .monthly, periodNumber: 1, taxCode: "C1257L", niCategory: .M, studentLoan: .plan5, pensionScheme: .netPay),
    ]

    private static func benchPayrollEngine() {
        let templates = benchTemplates
        let iterations = 100_000
        let count = templates.count

        var warmSink: Int64 = 0
        for i in 0..<2_000 {
            if let r = try? PayrollEngine.calculatePayslip(templates[i & 7]) {
                warmSink &+= r.netPayPence
            }
        }

        var best = Double.greatestFiniteMagnitude
        var checksum: Int64 = 0
        for _ in 0..<5 {
            let start = ContinuousClock.now
            var chk: Int64 = warmSink & 1
            for i in 0..<iterations {
                let r = try! PayrollEngine.calculatePayslip(templates[i % count])
                chk &+= r.netPayPence ^ r.payeTaxPence ^ r.employerNiPence
            }
            best = min(best, ms(since: start))
            checksum = chk
        }
        let rate = Double(iterations) / (best / 1_000.0)
        print(String(format: "1. PayrollEngine.calculatePayslip (100,000x):       %9.2f ms  (%12.0f payslips/sec) [chk=%lld]", best, rate, checksum))
        benchPayrollEngineParsed(templates: templates, iterations: iterations)
    }

    private static func createSyntheticHmrcDb10k(at path: String, count: Int) throws {
        try? FileManager.default.removeItem(atPath: path)
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK, let handle = db else {
            throw HmrcImportError.openFailed("Failed to create bench DB")
        }
        defer { sqlite3_close(handle) }

        guard sqlite3_exec(handle, schemaSQL(shared: true, r26Employer: true, ytd: true), nil, nil, nil) == SQLITE_OK else {
            throw HmrcImportError.queryFailed(String(cString: sqlite3_errmsg(handle)))
        }
        let seed = """
        INSERT INTO bptrti_employer VALUES (1, 'Albion Precision Engineering Ltd', '120/AB48291', '120PA00048291', '', '4829104829', '', '14 St Ann''s Square', 'Manchester', 'Greater Manchester', '', 'M2 7HQ', 2026, 1);
        INSERT INTO bpt_shared_employerpcd VALUES (1, 1, 'Albion Precision Engineering Ltd', '120/AB48291', '120PA00048291', '', '4829104829', 2026);
        INSERT INTO employers_r26_employer VALUES (1, '14 St Ann''s Square', 'Manchester', 'Greater Manchester', '', 'M2 7HQ', 1);
        """
        _ = sqlite3_exec(handle, seed, nil, nil, nil)
        _ = sqlite3_exec(handle, "BEGIN TRANSACTION;", nil, nil, nil)

        var stEmp: OpaquePointer?
        var stPcd: OpaquePointer?
        var stPayrolled: OpaquePointer?
        var stPaye: OpaquePointer?
        var stNic: OpaquePointer?
        var stSl: OpaquePointer?
        defer {
            sqlite3_finalize(stEmp)
            sqlite3_finalize(stPcd)
            sqlite3_finalize(stPayrolled)
            sqlite3_finalize(stPaye)
            sqlite3_finalize(stNic)
            sqlite3_finalize(stSl)
        }

        sqlite3_prepare_v2(handle, "INSERT INTO bptrti_employee VALUES (?, 1, 'payrolled')", -1, &stEmp, nil)
        sqlite3_prepare_v2(handle, "INSERT INTO bpt_shared_employeepayrolledpcd VALUES (?, ?, ?)", -1, &stPcd, nil)
        sqlite3_prepare_v2(handle, "INSERT INTO employees_r26_employeepayrolled VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", -1, &stPayrolled, nil)
        sqlite3_prepare_v2(handle, "INSERT INTO employee_ytd_data_r26_payeytd VALUES (?, ?, ?, ?)", -1, &stPaye, nil)
        sqlite3_prepare_v2(handle, "INSERT INTO employee_ytd_data_r26_nicytd VALUES (?, ?, ?, ?, ?, ?)", -1, &stNic, nil)
        sqlite3_prepare_v2(handle, "INSERT INTO employee_ytd_data_r26_slytd VALUES (?, ?, ?, ?, ?, ?)", -1, &stSl, nil)

        let titles = ["Mr", "Ms", "Mrs", "Dr"]
        let forenames = ["Alex", "Fiona", "Liam", "Hannah", "Oliver", "Priya", "Callum", "Sarah"]
        let surnames = ["Carter", "MacLeod", "O'Connor", "Patel", "Williams", "Davies", "Hughes", "Smith"]
        let codes = ["1257L", "S1257L", "C1257L", "BR", "K500", "1257L", "1257L", "0T"]
        let niLetters = ["A", "A", "M", "A", "C", "A", "H", "A"]

        for i in 1...count {
            let id = Int64(i)
            let code = codes[i & 7]
            let ni = niLetters[i & 7]
            let payStr = (i & 1) == 0 ? "7000.00" : "11000.50"
            let taxStr = (i & 1) == 0 ? "981.00" : "2634.82"
            let eeNiStr = (i & 1) == 0 ? "392.32" : "555.00"
            let erNiStr = (i & 1) == 0 ? "924.90" : "1524.90"

            sqlite3_reset(stEmp)
            sqlite3_bind_int64(stEmp, 1, id)
            sqlite3_step(stEmp)

            sqlite3_reset(stPcd)
            sqlite3_bind_int64(stPcd, 1, id)
            sqlite3_bind_int64(stPcd, 2, id)
            benchBindText(stPcd, 3, String(format: "QQ%06dC", i))
            sqlite3_step(stPcd)

            sqlite3_reset(stPayrolled)
            sqlite3_bind_int64(stPayrolled, 1, id)
            benchBindText(stPayrolled, 2, String(format: "EMP%05d", i))
            benchBindText(stPayrolled, 3, titles[i & 3])
            benchBindText(stPayrolled, 4, forenames[i & 7])
            benchBindText(stPayrolled, 5, surnames[(i >> 3) & 7])
            benchBindText(stPayrolled, 6, code)
            benchBindText(stPayrolled, 7, code)
            sqlite3_bind_int(stPayrolled, 8, (i & 15) == 0 ? 1 : 0)
            sqlite3_bind_int(stPayrolled, 9, (i & 15) == 0 ? 1 : 0)
            benchBindText(stPayrolled, 10, ni)
            sqlite3_bind_int(stPayrolled, 11, (i & 31) == 0 ? 1 : 0)
            benchBindText(stPayrolled, 12, (i & 31) == 0 ? "AN" : "")
            sqlite3_bind_int(stPayrolled, 13, (i & 3) == 0 ? 1 : 0)
            benchBindText(stPayrolled, 14, (i & 3) == 0 ? "02" : "")
            sqlite3_bind_int(stPayrolled, 15, (i & 7) == 0 ? 1 : 0)
            benchBindText(stPayrolled, 16, (i & 7) == 5 ? "W1" : "M1")
            benchBindText(stPayrolled, 17, payStr)
            benchBindText(stPayrolled, 18, taxStr)
            sqlite3_step(stPayrolled)

            sqlite3_reset(stPaye)
            sqlite3_bind_int64(stPaye, 1, id)
            sqlite3_bind_int64(stPaye, 2, id)
            benchBindText(stPaye, 3, payStr)
            benchBindText(stPaye, 4, taxStr)
            sqlite3_step(stPaye)

            sqlite3_reset(stNic)
            sqlite3_bind_int64(stNic, 1, id)
            sqlite3_bind_int64(stNic, 2, id)
            benchBindText(stNic, 3, ni)
            benchBindText(stNic, 4, payStr)
            benchBindText(stNic, 5, eeNiStr)
            benchBindText(stNic, 6, erNiStr)
            sqlite3_step(stNic)

            sqlite3_reset(stSl)
            sqlite3_bind_int64(stSl, 1, id)
            sqlite3_bind_int64(stSl, 2, id)
            benchBindText(stSl, 3, (i & 3) == 0 ? "188.00" : "0.00")
            benchBindText(stSl, 4, (i & 7) == 0 ? "105.00" : "0.00")
            benchBindText(stSl, 5, (i & 1) == 1 ? "298.00" : "0.00")
            benchBindText(stSl, 6, (i & 1) == 0 ? "238.40" : "0.00")
            sqlite3_step(stSl)
        }

        _ = sqlite3_exec(handle, "COMMIT;", nil, nil, nil)
    }

    /// HMRC-shaped schema (same column names/affinities as the real Basic PAYE Tools DB; slytd has no employee_id index, like the real one).
    private static func schemaSQL(shared: Bool, r26Employer: Bool, ytd: Bool) -> String {
        var s = """
        PRAGMA journal_mode = OFF;
        PRAGMA synchronous = OFF;
        CREATE TABLE bptrti_employer (
            id INTEGER PRIMARY KEY, name varchar(35) NOT NULL, payeref varchar(14) NOT NULL,
            accountsofficeref varchar(13) NOT NULL, sautr varchar(10) NOT NULL, cotaxref varchar(10) NOT NULL,
            econ varchar(9) NOT NULL, address1 varchar(35) NOT NULL, address2 varchar(35) NOT NULL,
            address3 varchar(35) NOT NULL, address4 varchar(35) NOT NULL, postcode varchar(10) NOT NULL,
            taxyear integer NULL, employernics bool NOT NULL
        );
        CREATE TABLE bptrti_employee (
            id integer NOT NULL PRIMARY KEY, employer_id integer NOT NULL, employeetype varchar(50) NOT NULL
        );
        CREATE INDEX bptrti_employee_employer_idx ON bptrti_employee (employer_id);
        CREATE TABLE employees_r26_employeepayrolled (
            employeepayrolledpcd_ptr_id INTEGER PRIMARY KEY,
            payrollid varchar(35) NOT NULL, title varchar(35) NOT NULL,
            forename varchar(35) NOT NULL, surname varchar(35) NOT NULL,
            taxcode varchar(8), taxcodeinuse varchar(8) NOT NULL,
            wk1mth1 bool, currentwk1mth1 bool, niletter varchar(1),
            actualdirector bool, nicmethod varchar(2),
            studentloan bool, studentloanplantype varchar(2),
            postgradloan bool, paymethod varchar(2),
            totalpaytodate decimal NOT NULL, totaltaxtodate decimal NOT NULL
        );

        """
        if shared {
            s += """
            CREATE TABLE bpt_shared_employerpcd (
                id INTEGER PRIMARY KEY, bptrti_employer_id INTEGER NOT NULL UNIQUE,
                name varchar(35) NOT NULL, payeref varchar(14) NOT NULL, accountsofficeref varchar(13) NOT NULL,
                sautr varchar(10) NOT NULL, cotaxref varchar(10) NOT NULL, taxyear INTEGER
            );
            CREATE TABLE bpt_shared_employeepayrolledpcd (
                employee_ptr_id INTEGER PRIMARY KEY, bptrti_employee_id INTEGER UNIQUE, nino varchar(9) NOT NULL
            );

            """
        }
        if r26Employer {
            s += """
            CREATE TABLE employers_r26_employer (
                employerpcd_ptr_id integer NOT NULL PRIMARY KEY,
                address1 varchar(35) NOT NULL, address2 varchar(35) NOT NULL,
                address3 varchar(35) NOT NULL, address4 varchar(35) NOT NULL,
                postcode varchar(10) NOT NULL, employernics bool NOT NULL
            );

            """
        }
        if ytd {
            s += """
            CREATE TABLE employee_ytd_data_r26_payeytd (
                id integer NOT NULL PRIMARY KEY, employee_id integer NOT NULL,
                totalpayinthisemployment decimal NOT NULL, totaltaxinthisemployment decimal NOT NULL
            );
            CREATE INDEX payeytd_emp_idx ON employee_ytd_data_r26_payeytd (employee_id);
            CREATE TABLE employee_ytd_data_r26_nicytd (
                id integer NOT NULL PRIMARY KEY, employee_id integer NOT NULL,
                niletter varchar(1) NOT NULL, payfornicsytd decimal NOT NULL,
                employeescontributionsytd decimal NOT NULL, employerscontributionsytd decimal NOT NULL
            );
            CREATE INDEX nicytd_emp_idx ON employee_ytd_data_r26_nicytd (employee_id);
            CREATE TABLE employee_ytd_data_r26_slytd (
                id INTEGER PRIMARY KEY, employee_id INTEGER NOT NULL,
                studentloandeductionytd decimal NOT NULL, postgradloandeductionytd decimal NOT NULL,
                pensioncontribpaidytd decimal NOT NULL, pensioncontribnotpaidytd decimal NOT NULL
            );

            """
        }
        return s
    }

    private static func benchHmrcSqliteImport10k() {
        let dbPath = "/tmp/bpt-bench-10k.db"
        defer { try? FileManager.default.removeItem(atPath: dbPath) }

        do {
            try createSyntheticHmrcDb10k(at: dbPath, count: 10_000)

            var runs: [Double] = []
            var empCount = 0
            var ytdSum: Int64 = 0
            for _ in 0..<7 {
                let start = ContinuousClock.now
                let snap = try HmrcImporter.importDatabase(at: dbPath)
                let elapsed = ms(since: start)
                runs.append(elapsed)
                empCount = snap.employees.count
                ytdSum = snap.employees.reduce(0) { $0 &+ $1.ytdPayPence &+ $1.ytdEeNiPence }
            }
            let sorted = runs.sorted()
            let medianMs = sorted[sorted.count / 2]
            let rate = Double(empCount) / (medianMs / 1_000.0)
            print(String(format: "2. HmrcImporter.importDatabase (10,000 emp, med/7): %7.2f ms  (%12.0f emp/sec)      [n=%d, chk=%lld, min=%.2f]", medianMs, rate, empCount, ytdSum, sorted[0]))
        } catch {
            fputs("  BENCH ERROR (SQLite 10k): \(error)\n", stderr)
        }
    }

    private static let xmlBenchEmployer = FpsEmployerInfo(taxOfficeNumber: "120", taxOfficeReference: "AB48291", accountsOfficeRef: "120PA00048291", employerName: "Albion Precision Engineering Ltd")
    private static let xmlBenchEmployee = FpsEmployeeInfo(payrollId: "EMP001", nino: "QQ123456C", title: "Mr", forename: "Alex", surname: "O'Connor", paymentDate: "2026-04-30")

    private static func benchRtiXmlRender10k() {
        let input = PayslipInput(grossPayPence: 350_000, frequency: .monthly, periodNumber: 1, taxCode: "1257L", niCategory: .A, studentLoan: .plan2, postgradLoan: true, pensionScheme: .reliefAtSource)
        let result = try! PayrollEngine.calculatePayslip(input)
        let employer = xmlBenchEmployer
        let employee = xmlBenchEmployee

        let iterations = 10_000
        _ = RtiXmlGenerator.renderFpsPreviewXml(employer: employer, employee: employee, input: input, result: result)

        var best = Double.greatestFiniteMagnitude
        var totalBytes = 0
        for _ in 0..<5 {
            let start = ContinuousClock.now
            var bytes = 0
            for _ in 0..<iterations {
                let xml = RtiXmlGenerator.renderFpsPreviewXml(employer: employer, employee: employee, input: input, result: result)
                bytes &+= xml.utf8.count
            }
            best = min(best, ms(since: start))
            totalBytes = bytes
        }
        let rate = Double(iterations) / (best / 1_000.0)
        print(String(format: "3. RtiXmlGenerator.renderFpsPreviewXml (10,000x):   %9.2f ms  (%12.0f docs/sec)     [bytes=%d]", best, rate, totalBytes))
    }

    private static func benchXmlSyntaxHighlight1k() {
        let input = PayslipInput(grossPayPence: 350_000, frequency: .monthly, periodNumber: 1, taxCode: "1257L", niCategory: .A, studentLoan: .plan2, postgradLoan: true, pensionScheme: .reliefAtSource)
        let result = try! PayrollEngine.calculatePayslip(input)
        let xml = RtiXmlGenerator.renderFpsPreviewXml(employer: FpsEmployerInfo(), employee: FpsEmployeeInfo(), input: input, result: result)

        let iterations = 1_000
        _ = XmlSyntaxHighlighter.highlight(xml, colorScheme: .dark)

        var best = Double.greatestFiniteMagnitude
        var totalRuns = 0
        for _ in 0..<3 {
            let start = ContinuousClock.now
            var runs = 0
            for _ in 0..<iterations {
                let attr = XmlSyntaxHighlighter.highlight(xml, colorScheme: .dark)
                runs &+= attr.runs.count
            }
            best = min(best, ms(since: start))
            totalRuns = runs
        }
        let rate = Double(iterations) / (best / 1_000.0)
        print(String(format: "4. XmlSyntaxHighlighter.highlight (1,000x):         %9.2f ms  (%12.0f docs/sec)     [runs=%d]", best, rate, totalRuns))

        // 4b. What SwiftUI actually pays on every body evaluation while the XML tab is visible: a cache hit.
        MainActor.assumeIsolated {
            let cache = XmlRenderCache()
            _ = cache.render(xml, colorScheme: .dark)
            let start = ContinuousClock.now
            var lines = 0
            for _ in 0..<iterations {
                lines &+= cache.render(xml, colorScheme: .dark).lineNumbers.utf8.count
            }
            let cachedMs = ms(since: start)
            print(String(format: "4b. XmlRenderCache.render, warm hit (1,000 body evals): %6.3f ms  (%12.0f evals/sec)    [chk=%d]", cachedMs, Double(iterations) / (cachedMs / 1_000.0), lines))
        }
    }

    // MARK: Parity Dump (used to prove byte-for-byte identical behaviour before/after optimisation)

    private static func writeParityDump(to dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func write(_ name: String, _ text: String) {
            try? text.write(toFile: dir + "/" + name, atomically: true, encoding: .utf8)
        }
        write("engine.txt", dumpEngine())
        write("money.txt", dumpMoney())
        write("xml.txt", dumpXml())
        write("highlight.txt", dumpHighlight())
        write("import-edge-full.txt", dumpImport(script: edgeScript(shared: true, r26Employer: true, ytd: true)))
        write("import-edge-noshared.txt", dumpImport(script: edgeScript(shared: false, r26Employer: true, ytd: true)))
        write("import-edge-core.txt", dumpImport(script: edgeScript(shared: false, r26Employer: false, ytd: false)))
        write("import-edge-noytd-shared.txt", dumpImport(script: edgeScript(shared: true, r26Employer: false, ytd: false)))
        let path = "/tmp/bpt-bench-dump-10k.db"
        defer { try? FileManager.default.removeItem(atPath: path) }
        if (try? createSyntheticHmrcDb10k(at: path, count: 10_000)) != nil, let snap = try? HmrcImporter.importDatabase(at: path) {
            write("import-10k.txt", snap.employers.map { String(describing: $0) }.joined(separator: "\n") + "\n" + snap.employees.map { String(describing: $0) }.joined(separator: "\n"))
        }
        print("Parity dump written to \(dir)")
    }

    private static func dumpEngine() -> String {
        let codes = [
            "1257L", "S1257L", "C1257L", "1383M", "1131N", "BR", "D0", "D1", "SD0", "SD1", "SD2", "SD3", "CD2", "CD0", "0T", "NT",
            "K500", "K5000", "S0T", "  1257l  ", "1257l w1", "1257L M1", "1257LW1", "1257LM1", "1257LX", "1257L X", "k500 x", "BR X", "BR W1",
            "INVALID", "", "  ", "X", "L", "1257", "K", "S", "C", "1257Z", "S K100", "é1257L", "1257L\n", "\t1257L", "1000000L", "999999L",
            "NTX", "NT W1", "1257 L", "SBR", "CBR", "SNT", "D", "D4", "SD4", "0t", "T", "0L", "00T", "K0", "1257LX1", "S1257LX", "c1257l m1",
            "W1", "M1", " W1", "XX", "X X", "1257L  W1", "1257L\tW1", "K500W1", "S 1257L", "1257\u{00A0}L", "１２５７L", "0T W1", "S0T X",
        ]
        let variants: [PayslipInput] = [
            PayslipInput(grossPayPence: 350_000, frequency: .monthly, periodNumber: 1),
            PayslipInput(grossPayPence: 5_000_000, frequency: .monthly, periodNumber: 5, ytdTaxablePayPence: 10_000_000, ytdTaxPaidPence: 2_000_000, studentLoan: .plan1, postgradLoan: true, pensionScheme: .netPay, pensionBasis: .totalPay),
            PayslipInput(grossPayPence: 0, frequency: .weekly, periodNumber: 20, ytdTaxablePayPence: 1_000_000, ytdTaxPaidPence: 100_000, studentLoan: .none, pensionScheme: .none),
            PayslipInput(grossPayPence: 75_000, frequency: .weekly, periodNumber: 53),
            PayslipInput(grossPayPence: 14_257_000, frequency: .monthly, periodNumber: 12, niCategory: .B, directorMethod: .annual, ytdNiPayPence: 2_000_000, ytdEeNiPence: 12_000, ytdErNiPence: 90_000, studentLoan: .plan5),
            PayslipInput(grossPayPence: 100_000, frequency: .monthly, periodNumber: 2, niCategory: .J, studentLoan: .plan4, pensionScheme: .reliefAtSource, pensionEeBps: 800, pensionErBps: 450),
            PayslipInput(grossPayPence: 2_999_999, frequency: .weekly, periodNumber: 9, niCategory: .X, pensionScheme: .reliefAtSource),
            PayslipInput(grossPayPence: 123_457, frequency: .monthly, periodNumber: 7, niCategory: .H, studentLoan: .plan2),
        ]
        var out = ""
        for code in codes {
            for w in [false, true] {
                out += "PARSE|\(code.debugDescription)|\(w)|"
                do { out += String(describing: try PayrollEngine.parseTaxCode(code, w1m1: w)) } catch { out += "ERR \(error)" }
                out += "\n"
                for (vi, v) in variants.enumerated() {
                    var input = v
                    input.taxCode = code
                    input.w1m1 = w
                    out += "CALC|\(code.debugDescription)|\(w)|v\(vi)|"
                    do { out += String(describing: try PayrollEngine.calculatePayslip(input)) } catch { out += "ERR \(error)" }
                    out += "\n"
                }
            }
        }
        // Sweep of gross values across all NI categories / loans / pension modes (no tax-code string involved)
        for cat in NiCategory.allCases {
            for freq in PayFrequency.allCases {
                for gross in stride(from: Int64(0), through: 6_000_000, by: 37_313) {
                    let ni = PayrollEngine.calculateNi(category: cat, frequency: freq, nicablePayPence: gross)
                    let sl = PayrollEngine.calculateStudentLoan(plan: .plan2, frequency: freq, nicablePayPence: gross)
                    let pg = PayrollEngine.calculatePostgradLoan(active: true, frequency: freq, nicablePayPence: gross)
                    let pe = PayrollEngine.calculatePension(scheme: .reliefAtSource, basis: .qualifyingEarnings, frequency: freq, grossPayPence: gross, eeBps: 500, erBps: 300)
                    out += "SWEEP|\(cat)|\(freq)|\(gross)|\(ni)|\(sl)|\(pg)|\(pe)\n"
                }
            }
        }
        return out
    }

    private static func dumpMoney() -> String {
        let values: [Int64] = [0, 1, 9, 10, 99, 100, 101, 999, 1_000, 99_999, 100_000, 123_456_789, 350_000, 49_050, -1, -9, -99, -100, -12_345, -100_000_000, 99_999_999_999, 1_234_567_890_123, Int64.max, Int64.min, Int64.min + 1, -999_999]
        var out = ""
        for v in values {
            out += "\(v)|\(MoneyFormat.gbp(v))|\(MoneyFormat.rtiDecimal(v))|\(MoneyFormat.bpsPercent(v % 10_000))\n"
        }
        for raw in ["£3,500.50", "3500", "bad", "-490.50", "+12.345", " 1 2 3 .4 ", ".5", "5.", "", "-", "1.2.3", "£", "007.994", "0.005", "99999999999999999999", "1,000,000.999", "\t12.50\n", "12\t.50", "é1"] {
            out += "PARSE|\(raw.debugDescription)|\(String(describing: MoneyFormat.parsePoundsToPence(raw)))\n"
        }
        return out
    }

    private static func dumpXml() -> String {
        let employers = [
            xmlBenchEmployer,
            FpsEmployerInfo(taxOfficeNumber: "121", taxOfficeReference: "Z&Z<9>", accountsOfficeRef: "AO\"'x", employerName: "Smith & Co <UK> \"Q\" 'q'", addressLine: "1 High St", periodEndDate: "2027-04-05"),
        ]
        let employees = [
            xmlBenchEmployee,
            FpsEmployeeInfo(payrollId: "E&1", nino: "", title: "", forename: "Alex & Co", surname: "O'Connor <Jr> \"X\"", dob: "", gender: "", paymentDate: "2026-06-30", hoursWorked: "C"),
            FpsEmployeeInfo(payrollId: "É001 ünïcode 😀", nino: "QQ123456C", title: "Dr", forename: "Zoë", surname: "Müller", paymentDate: "2026-04-30"),
        ]
        var out = ""
        var n = 0
        for input in benchTemplates + [PayslipInput(grossPayPence: 350_000, taxCode: "1257L", w1m1: true), PayslipInput(grossPayPence: 90_000, frequency: .weekly, periodNumber: 3, taxCode: "BR", pensionScheme: .none)] {
            guard let result = try? PayrollEngine.calculatePayslip(input) else { continue }
            for er in employers {
                for ee in employees {
                    n += 1
                    out += "=== \(n) ===\n"
                    out += RtiXmlGenerator.renderFpsPreviewXml(employer: er, employee: ee, input: input, result: result)
                }
            }
        }
        for s in ["", "plain", "a&b<c>d\"e'f", "&&&", "é&ü", "<>", "'\""] {
            out += "ESC|\(RtiXmlGenerator.escapeText(s))|\(RtiXmlGenerator.escapeAttr(s))\n"
        }
        return out
    }

    private static func dumpHighlight() -> String {
        var out = ""
        let input = PayslipInput(grossPayPence: 350_000, frequency: .monthly, periodNumber: 1, taxCode: "1257L", niCategory: .A, studentLoan: .plan2, postgradLoan: true, pensionScheme: .reliefAtSource)
        let result = try! PayrollEngine.calculatePayslip(input)
        let docs = [
            RtiXmlGenerator.renderFpsPreviewXml(employer: xmlBenchEmployer, employee: xmlBenchEmployee, input: input, result: result),
            "<!-- c --><a x=\"1\" y='2'>12.50</a><b/>text &amp; more<c  d = \"v\"  />\n<?pi x?><x>-3</x><y>1.2.3</y><z>é</z>",
            "<unterminated attr=\"abc",
            "<!-- never closed",
            "",
        ]
        for scheme in [ColorScheme.dark, ColorScheme.light] {
            for doc in docs {
                let attr = XmlSyntaxHighlighter.highlight(doc, colorScheme: scheme)
                var colors: [Color?] = []
                var fonts: [Font?] = []
                out += "--- \(scheme) len=\(doc.utf8.count) text-equal=\(String(attr.characters) == doc)\n"
                for run in attr.runs {
                    let text = String(attr.characters[run.range])
                    let c = run.foregroundColor
                    let f = run.font
                    var ci = colors.firstIndex(where: { $0 == c })
                    if ci == nil { colors.append(c); ci = colors.count - 1 }
                    var fi = fonts.firstIndex(where: { $0 == f })
                    if fi == nil { fonts.append(f); fi = fonts.count - 1 }
                    out += "\(text.debugDescription)|c\(ci!)|f\(fi!)\n"
                }
            }
        }
        return out
    }

    private static func edgeScript(shared: Bool, r26Employer: Bool, ytd: Bool) -> String {
        var s = schemaSQL(shared: shared, r26Employer: r26Employer, ytd: ytd)
        let p4 = shared ? 40 : 4
        s += """
        INSERT INTO bptrti_employer VALUES (1,'Acme & Co <Ltd>','120/AB12345','120PA00012345','','1234567890','','10 High St','Manchester','','','M1 1AA',2026,1);
        INSERT INTO bptrti_employer VALUES (2,'Beta Ltd','121/ZZ99999','121PA00099999','','','','1 Low Rd','','','','B1 1BB',NULL,0);
        INSERT INTO bptrti_employee VALUES (1,1,'p'),(2,1,'p'),(3,1,'p'),(4,1,'p'),(5,1,'p'),(6,1,'p'),(7,2,'p'),(8,2,'p'),(9,2,'p');
        INSERT INTO employees_r26_employeepayrolled VALUES (1,'E001','Mr','Alex','Carter','1257L','1257L',0,0,'A',0,'',1,'02',0,'M1','7000.00','981.00');
        INSERT INTO employees_r26_employeepayrolled VALUES (2,'E002','Ms','Fiona','MacLeod','S1257L','',0,1,'A',0,'',0,'',0,'M1','1100.5','263.482');
        INSERT INTO employees_r26_employeepayrolled VALUES (3,'E003','','','','','',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,'1234.567','0');
        INSERT INTO employees_r26_employeepayrolled VALUES (\(p4),'E004','Dr','Priya','Patel','K500','K500',1,1,'C',1,'AN',1,'Plan 4',1,'W1','500','50');
        INSERT INTO employees_r26_employeepayrolled VALUES (5,'E005','Mr','Sam','Nolan','1257L','1257L',0,0,'',0,'',0,'',0,'','2000','200');
        INSERT INTO employees_r26_employeepayrolled VALUES (6,'E006','Mrs','Eve','Hughes','1257L','1257L',0,0,'A',0,'',0,'',0,'M1','£1,234.50','£100');
        INSERT INTO employees_r26_employeepayrolled VALUES (7,'E007','Mr','O''Neil','Smith','BR','BR',0,0,'B',0,'',0,'',0,'M1','3000.00','600.00');
        INSERT INTO employees_r26_employeepayrolled VALUES (9,'E009','Mr','No','Shared','1257L','1257L',0,0,'A',0,'',0,'',0,'M1','10','1');

        """
        if shared {
            s += """
            INSERT INTO bpt_shared_employerpcd VALUES (11,1,'Acme','120/AB12345','120PA00012345','','1234567890',2026);
            INSERT INTO bpt_shared_employeepayrolledpcd VALUES (1,1,'QQ000001A'),(2,2,'QQ000002A'),(3,3,'QQ000003A'),(40,4,'QQ000004A'),(5,5,'QQ000005A'),(6,6,'QQ000006A'),(7,7,'QQ000007A'),(8,8,'QQ000008A');

            """
        }
        if r26Employer {
            s += "INSERT INTO employers_r26_employer VALUES (\(shared ? 11 : 1),'10 High St','Manchester','Lancashire','','M1 1AA',1);\n"
        }
        if ytd {
            s += """
            INSERT INTO employee_ytd_data_r26_payeytd VALUES (1,1,'7000.00','981.00'),(2,2,'1100.50','263.48'),(3,2,'2200.99','500.005'),(4,\(p4),'999.99','99.99'),(5,4,'111','11'),(6,7,'3000.1','600.1');
            INSERT INTO employee_ytd_data_r26_nicytd VALUES (1,1,'A','7000.00','392.32','924.90'),(2,1,'','100.00','1.00','2.00'),(3,4,'C','200','20','30'),(4,5,'C','2000','0','300'),(5,7,'B','3000.10','100.05','450.5');
            INSERT INTO employee_ytd_data_r26_slytd VALUES (1,1,'188.00','0.00','0.00','238.40'),(2,9,'1','2','3','4'),(3,\(p4),'50','0','10','0'),(4,\(p4),'60','0','11','0');

            """
        }
        return s
    }

    private static func dumpImport(script: String) -> String {
        let path = "/tmp/bpt-bench-edge-\(UUID().uuidString).db"
        defer { try? FileManager.default.removeItem(atPath: path) }
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK, let handle = db else { return "OPEN FAILED" }
        let rc = sqlite3_exec(handle, script, nil, nil, nil)
        let err = String(cString: sqlite3_errmsg(handle))
        sqlite3_close(handle)
        guard rc == SQLITE_OK else { return "SCRIPT FAILED: \(err)" }
        do {
            let before = try Data(contentsOf: URL(fileURLWithPath: path))
            let snap = try HmrcImporter.importDatabase(at: path)
            let after = try Data(contentsOf: URL(fileURLWithPath: path))
            return "readOnly=\(snap.readOnly) untouched=\(before == after)\n"
                + snap.employers.map { String(describing: $0) }.joined(separator: "\n") + "\n"
                + snap.employees.map { String(describing: $0) }.joined(separator: "\n") + "\n"
        } catch {
            return "IMPORT ERROR: \(error)"
        }
    }

    /// Fast path: tax codes parsed once per employee, reused for every payslip in a batch run.
    private static func benchPayrollEngineParsed(templates: [PayslipInput], iterations: Int) {
        let codes = templates.map { try! PayrollEngine.parseTaxCode($0.taxCode, w1m1: $0.w1m1) }
        let count = templates.count
        var best = Double.greatestFiniteMagnitude
        var checksum: Int64 = 0
        for _ in 0..<5 {
            let start = ContinuousClock.now
            var chk: Int64 = 0
            for i in 0..<iterations {
                let k = i % count
                let r = try! PayrollEngine.calculatePayslip(templates[k], parsedCode: codes[k])
                chk &+= r.netPayPence ^ r.payeTaxPence ^ r.employerNiPence
            }
            best = min(best, ms(since: start))
            checksum = chk
        }
        let rate = Double(iterations) / (best / 1_000.0)
        print(String(format: "1b. calculatePayslip(parsedCode:) fast path (100,000x): %7.2f ms  (%12.0f payslips/sec) [chk=%lld]", best, rate, checksum))
    }
}

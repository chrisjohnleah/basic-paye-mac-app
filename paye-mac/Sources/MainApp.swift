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

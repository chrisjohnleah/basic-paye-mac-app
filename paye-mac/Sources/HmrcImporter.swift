import Foundation
import SQLite3

// MARK: - Imported Domain Records

public enum HmrcImportError: Error, Equatable, Sendable, LocalizedError {
    case fileNotFound(String)
    case openFailed(String)
    case queryFailed(String)

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            return "HMRC database not found at \(path)."
        case .openFailed(let detail):
            return "Could not open HMRC SQLite database read-only: \(detail)"
        case .queryFailed(let detail):
            return "Could not read HMRC payroll tables: \(detail)"
        }
    }
}

public struct ImportedEmployer: Equatable, Hashable, Sendable, Identifiable {
    public let id: Int64
    public let name: String
    public let payeRef: String
    public let accountsOfficeRef: String
    public let saUtr: String
    public let coTaxRef: String
    public let address1: String
    public let address2: String
    public let address3: String
    public let address4: String
    public let postcode: String
    public let taxYear: Int64
    public let employerNics: Bool

    public var formattedAddress: String {
        [address1, address2, address3, address4, postcode]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    public func toFpsEmployerInfo() -> FpsEmployerInfo {
        let (officeNo, officeRef) = RtiXmlGenerator.splitPayeRef(payeRef)
        return FpsEmployerInfo(
            taxOfficeNumber: officeNo.isEmpty ? "120" : officeNo,
            taxOfficeReference: officeRef.isEmpty ? "AB12345" : officeRef,
            accountsOfficeRef: accountsOfficeRef.isEmpty ? "120PA00012345" : accountsOfficeRef,
            employerName: name.isEmpty ? "Example Employer Ltd" : name,
            addressLine: formattedAddress,
            periodEndDate: TaxYear2026.endDate
        )
    }
}

public struct ImportedEmployee: Equatable, Hashable, Sendable, Identifiable {
    public let id: Int64
    public let employerId: Int64
    public let payrollId: String
    public let title: String
    public let forename: String
    public let surname: String
    public let nino: String
    public let taxCode: String
    public let w1m1: Bool
    public let niLetter: String
    public let isDirector: Bool
    public let nicMethod: String
    public let studentLoanPlan: String
    public let postgradLoan: Bool
    public let payMethod: String
    public let ytdPayPence: Int64
    public let ytdTaxPence: Int64
    public let ytdNiPayPence: Int64
    public let ytdEeNiPence: Int64
    public let ytdErNiPence: Int64
    public let ytdStudentLoanPence: Int64
    public let ytdPostgradLoanPence: Int64
    public let ytdPensionPaidPence: Int64
    public let ytdPensionNotPaidPence: Int64
    /// Optional suggested gross pay for sample employees or inferred from YTD.
    public let suggestedGrossPayPence: Int64?

    public var fullName: String {
        [title, forename, surname]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    public var displayNameNoTitle: String {
        [forename, surname]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    public var parsedFrequency: PayFrequency {
        let code = payMethod.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return code.hasPrefix("W") ? .weekly : .monthly
    }

    public var parsedNiCategory: NiCategory {
        NiCategory.parse(niLetter) ?? .A
    }

    public var parsedStudentLoan: StudentLoanPlan {
        StudentLoanPlan.parse(studentLoanPlan)
    }

    public var parsedDirectorMethod: DirectorNiMethod {
        if isDirector && nicMethod.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "AN" {
            return .annual
        }
        return .nonDirector
    }

    public func toFpsEmployeeInfo(paymentDate: String = "2026-06-30") -> FpsEmployeeInfo {
        FpsEmployeeInfo(
            payrollId: payrollId.isEmpty ? "EMP\(id)" : payrollId,
            nino: nino,
            title: title,
            forename: forename.isEmpty ? "Employee" : forename,
            surname: surname.isEmpty ? "#\(id)" : surname,
            dob: "1990-05-15",
            gender: "U",
            paymentDate: paymentDate,
            hoursWorked: "C"
        )
    }
}

public struct PayrollSnapshot: Equatable, Sendable {
    public let sourcePath: String
    public let sourceLabel: String
    public let isSampleData: Bool
    public let readOnly: Bool
    public let employers: [ImportedEmployer]
    public let employees: [ImportedEmployee]
}

// MARK: - Strictly Read-Only HMRC SQLite Importer

public enum HmrcImporter {
    public static func defaultCandidatePaths() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/HMRC/payetools-rti/sqlite3.db",
            "\(home)/HMRC/Basic PAYE Tools/sqlite3.db",
            "\(home)/Library/Application Support/HMRC/payetools-rti/sqlite3.db",
            "/Applications/HMRC/payetools-rti/Basic PAYE Tools.app/Contents/Helpers/rti.app/Contents/Resources/sqlite3.db",
        ]
    }

    public static func firstExistingDefaultPath() -> String? {
        defaultCandidatePaths().first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Open an HMRC Basic PAYE Tools `sqlite3.db` strictly READ-ONLY (`SQLITE_OPEN_READONLY`).
    /// Never writes, migrates, or touches the source database file.
    public static func importDatabase(at path: String) throws -> PayrollSnapshot {
        guard FileManager.default.fileExists(atPath: path) else {
            throw HmrcImportError.fileNotFound(path)
        }

        var db: OpaquePointer?
        let openRc = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil)
        guard openRc == SQLITE_OK, let handle = db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3 error \(openRc)"
            if let db { sqlite3_close(db) }
            throw HmrcImportError.openFailed(msg)
        }
        defer { sqlite3_close(handle) }

        // Enforce query_only pragma as a belt-and-braces guard against any accidental write.
        _ = sqlite3_exec(handle, "PRAGMA query_only = ON;", nil, nil, nil)

        let employers = try readEmployers(db: handle)
        let employees = try readEmployees(db: handle)

        return PayrollSnapshot(
            sourcePath: path,
            sourceLabel: URL(fileURLWithPath: path).lastPathComponent,
            isSampleData: false,
            readOnly: true,
            employers: employers,
            employees: employees
        )
    }

    // MARK: Private SQLite Helpers

    private static func sqliteError(_ db: OpaquePointer) -> String {
        String(cString: sqlite3_errmsg(db))
    }

    private static func tableExists(db: OpaquePointer, name: String) -> Bool {
        let sql = "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            return false
        }
        defer { sqlite3_finalize(s) }
        name.withCString { cStr in
            _ = sqlite3_bind_text(s, 1, cStr, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        return sqlite3_step(s) == SQLITE_ROW
    }

    private static func colString(_ stmt: OpaquePointer, _ idx: Int32) -> String {
        switch sqlite3_column_type(stmt, idx) {
        case SQLITE_TEXT:
            guard let ptr = sqlite3_column_text(stmt, idx) else { return "" }
            return String(cString: ptr)
        case SQLITE_INTEGER:
            return String(sqlite3_column_int64(stmt, idx))
        case SQLITE_FLOAT:
            let d = Decimal(sqlite3_column_double(stmt, idx))
            return NSDecimalNumber(decimal: d).stringValue
        default:
            return ""
        }
    }

    private static func colInt64(_ stmt: OpaquePointer, _ idx: Int32) -> Int64 {
        switch sqlite3_column_type(stmt, idx) {
        case SQLITE_INTEGER:
            return sqlite3_column_int64(stmt, idx)
        case SQLITE_TEXT:
            let s = colString(stmt, idx).trimmingCharacters(in: .whitespacesAndNewlines)
            return Int64(s) ?? 0
        case SQLITE_FLOAT:
            return Int64(sqlite3_column_double(stmt, idx))
        default:
            return 0
        }
    }

    private static func colBool(_ stmt: OpaquePointer, _ idx: Int32) -> Bool {
        switch sqlite3_column_type(stmt, idx) {
        case SQLITE_INTEGER:
            return sqlite3_column_int64(stmt, idx) != 0
        case SQLITE_TEXT:
            let s = colString(stmt, idx).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return s == "1" || s == "true"
        case SQLITE_FLOAT:
            return sqlite3_column_double(stmt, idx) != 0.0
        default:
            return false
        }
    }

    private static func colPence(_ stmt: OpaquePointer, _ idx: Int32) -> Int64 {
        switch sqlite3_column_type(stmt, idx) {
        case SQLITE_INTEGER:
            return sqlite3_column_int64(stmt, idx) * 100
        case SQLITE_TEXT:
            return MoneyFormat.parsePoundsToPence(colString(stmt, idx)) ?? 0
        case SQLITE_FLOAT:
            let raw = sqlite3_column_double(stmt, idx)
            let dec = Decimal(raw) * 100
            var rounded = Decimal()
            var mutable = dec
            NSDecimalRound(&rounded, &mutable, 0, .plain)
            return NSDecimalNumber(decimal: rounded).int64Value
        default:
            return 0
        }
    }

    private static func readEmployers(db: OpaquePointer) throws -> [ImportedEmployer] {
        guard tableExists(db: db, name: "bptrti_employer") else { return [] }

        let hasR26 = tableExists(db: db, name: "employers_r26_employer")
        let hasShared = tableExists(db: db, name: "bpt_shared_employerpcd")

        let sql: String
        if hasR26 && hasShared {
            sql = """
            SELECT e.id, e.name, e.payeref, e.accountsofficeref, e.sautr, e.cotaxref,
                   COALESCE(NULLIF(r.address1, ''), e.address1),
                   COALESCE(NULLIF(r.address2, ''), e.address2),
                   COALESCE(NULLIF(r.address3, ''), e.address3),
                   COALESCE(NULLIF(r.address4, ''), e.address4),
                   COALESCE(NULLIF(r.postcode, ''), e.postcode),
                   COALESCE(e.taxyear, 2026),
                   COALESCE(r.employernics, e.employernics)
            FROM bptrti_employer e
            LEFT JOIN bpt_shared_employerpcd p ON p.bptrti_employer_id = e.id
            LEFT JOIN employers_r26_employer r ON r.employerpcd_ptr_id = COALESCE(p.id, e.id)
            ORDER BY e.id
            """
        } else if hasR26 {
            sql = """
            SELECT e.id, e.name, e.payeref, e.accountsofficeref, e.sautr, e.cotaxref,
                   COALESCE(NULLIF(r.address1, ''), e.address1),
                   COALESCE(NULLIF(r.address2, ''), e.address2),
                   COALESCE(NULLIF(r.address3, ''), e.address3),
                   COALESCE(NULLIF(r.address4, ''), e.address4),
                   COALESCE(NULLIF(r.postcode, ''), e.postcode),
                   COALESCE(e.taxyear, 2026),
                   COALESCE(r.employernics, e.employernics)
            FROM bptrti_employer e
            LEFT JOIN employers_r26_employer r ON r.employerpcd_ptr_id = e.id
            ORDER BY e.id
            """
        } else {
            sql = """
            SELECT id, name, payeref, accountsofficeref, sautr, cotaxref,
                   address1, address2, address3, address4, postcode,
                   COALESCE(taxyear, 2026), employernics
            FROM bptrti_employer
            ORDER BY id
            """
        }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            throw HmrcImportError.queryFailed(sqliteError(db))
        }
        defer { sqlite3_finalize(s) }

        var employers: [ImportedEmployer] = []
        while sqlite3_step(s) == SQLITE_ROW {
            employers.append(
                ImportedEmployer(
                    id: colInt64(s, 0),
                    name: colString(s, 1),
                    payeRef: colString(s, 2),
                    accountsOfficeRef: colString(s, 3),
                    saUtr: colString(s, 4),
                    coTaxRef: colString(s, 5),
                    address1: colString(s, 6),
                    address2: colString(s, 7),
                    address3: colString(s, 8),
                    address4: colString(s, 9),
                    postcode: colString(s, 10),
                    taxYear: colInt64(s, 11),
                    employerNics: colBool(s, 12)
                )
            )
        }
        return employers
    }

    private struct PayeYtdRow {
        let payPence: Int64
        let taxPence: Int64
    }

    private struct NicYtdRow {
        var niLetter: String
        var niPayPence: Int64
        var eeNiPence: Int64
        var erNiPence: Int64
    }

    private struct SlYtdRow {
        let slPence: Int64
        let pglPence: Int64
        let pensionPaidPence: Int64
        let pensionNotPaidPence: Int64
    }

    private static func readPayeYtdMap(db: OpaquePointer) throws -> [Int64: PayeYtdRow] {
        guard tableExists(db: db, name: "employee_ytd_data_r26_payeytd") else { return [:] }
        let sql = "SELECT employee_id, totalpayinthisemployment, totaltaxinthisemployment FROM employee_ytd_data_r26_payeytd ORDER BY id"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            throw HmrcImportError.queryFailed(sqliteError(db))
        }
        defer { sqlite3_finalize(s) }

        var map: [Int64: PayeYtdRow] = [:]
        while sqlite3_step(s) == SQLITE_ROW {
            let empId = colInt64(s, 0)
            map[empId] = PayeYtdRow(payPence: colPence(s, 1), taxPence: colPence(s, 2))
        }
        return map
    }

    private static func readNicYtdMap(db: OpaquePointer) throws -> [Int64: NicYtdRow] {
        guard tableExists(db: db, name: "employee_ytd_data_r26_nicytd") else { return [:] }
        let sql = "SELECT employee_id, niletter, payfornicsytd, employeescontributionsytd, employerscontributionsytd FROM employee_ytd_data_r26_nicytd ORDER BY id"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            throw HmrcImportError.queryFailed(sqliteError(db))
        }
        defer { sqlite3_finalize(s) }

        var map: [Int64: NicYtdRow] = [:]
        while sqlite3_step(s) == SQLITE_ROW {
            let empId = colInt64(s, 0)
            let letter = colString(s, 1)
            let pay = colPence(s, 2)
            let ee = colPence(s, 3)
            let er = colPence(s, 4)
            if var prev = map[empId] {
                if !letter.isEmpty { prev.niLetter = letter }
                prev.niPayPence += pay
                prev.eeNiPence += ee
                prev.erNiPence += er
                map[empId] = prev
            } else {
                map[empId] = NicYtdRow(niLetter: letter, niPayPence: pay, eeNiPence: ee, erNiPence: er)
            }
        }
        return map
    }

    private static func readSlYtdMap(db: OpaquePointer) throws -> [Int64: SlYtdRow] {
        guard tableExists(db: db, name: "employee_ytd_data_r26_slytd") else { return [:] }
        let sql = "SELECT employee_id, studentloandeductionytd, postgradloandeductionytd, pensioncontribpaidytd, pensioncontribnotpaidytd FROM employee_ytd_data_r26_slytd ORDER BY id"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            throw HmrcImportError.queryFailed(sqliteError(db))
        }
        defer { sqlite3_finalize(s) }

        var map: [Int64: SlYtdRow] = [:]
        while sqlite3_step(s) == SQLITE_ROW {
            let empId = colInt64(s, 0)
            map[empId] = SlYtdRow(
                slPence: colPence(s, 1),
                pglPence: colPence(s, 2),
                pensionPaidPence: colPence(s, 3),
                pensionNotPaidPence: colPence(s, 4)
            )
        }
        return map
    }

    private static func readEmployees(db: OpaquePointer) throws -> [ImportedEmployee] {
        guard tableExists(db: db, name: "bptrti_employee"),
              tableExists(db: db, name: "employees_r26_employeepayrolled")
        else { return [] }

        let payeMap = try readPayeYtdMap(db: db)
        let nicMap = try readNicYtdMap(db: db)
        let slMap = try readSlYtdMap(db: db)

        let hasShared = tableExists(db: db, name: "bpt_shared_employeepayrolledpcd")
        let sql: String
        if hasShared {
            sql = """
            SELECT e.id, e.employer_id, COALESCE(p.employee_ptr_id, e.id),
                   COALESCE(r.payrollid, ''), COALESCE(r.title, ''), COALESCE(r.forename, ''), COALESCE(r.surname, ''),
                   COALESCE(p.nino, ''),
                   COALESCE(NULLIF(r.taxcodeinuse, ''), COALESCE(r.taxcode, '')),
                   COALESCE(r.currentwk1mth1, COALESCE(r.wk1mth1, 0)),
                   COALESCE(r.niletter, ''), COALESCE(r.actualdirector, 0), COALESCE(r.nicmethod, ''),
                   COALESCE(r.studentloan, 0), COALESCE(r.studentloanplantype, ''),
                   COALESCE(r.postgradloan, 0), COALESCE(r.paymethod, ''),
                   r.totalpaytodate, r.totaltaxtodate
            FROM bptrti_employee e
            LEFT JOIN bpt_shared_employeepayrolledpcd p ON p.bptrti_employee_id = e.id
            INNER JOIN employees_r26_employeepayrolled r ON r.employeepayrolledpcd_ptr_id = COALESCE(p.employee_ptr_id, e.id)
            ORDER BY e.id
            """
        } else {
            sql = """
            SELECT e.id, e.employer_id, e.id,
                   COALESCE(r.payrollid, ''), COALESCE(r.title, ''), COALESCE(r.forename, ''), COALESCE(r.surname, ''),
                   '',
                   COALESCE(NULLIF(r.taxcodeinuse, ''), COALESCE(r.taxcode, '')),
                   COALESCE(r.currentwk1mth1, COALESCE(r.wk1mth1, 0)),
                   COALESCE(r.niletter, ''), COALESCE(r.actualdirector, 0), COALESCE(r.nicmethod, ''),
                   COALESCE(r.studentloan, 0), COALESCE(r.studentloanplantype, ''),
                   COALESCE(r.postgradloan, 0), COALESCE(r.paymethod, ''),
                   r.totalpaytodate, r.totaltaxtodate
            FROM bptrti_employee e
            INNER JOIN employees_r26_employeepayrolled r ON r.employeepayrolledpcd_ptr_id = e.id
            ORDER BY e.id
            """
        }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            throw HmrcImportError.queryFailed(sqliteError(db))
        }
        defer { sqlite3_finalize(s) }

        var employees: [ImportedEmployee] = []
        while sqlite3_step(s) == SQLITE_ROW {
            let empId = colInt64(s, 0)
            let employerId = colInt64(s, 1)
            let ptrId = colInt64(s, 2)
            let payrollId = colString(s, 3)
            let title = colString(s, 4)
            let forename = colString(s, 5)
            let surname = colString(s, 6)
            let nino = colString(s, 7)
            let taxCode = colString(s, 8)
            let w1m1 = colBool(s, 9)
            var niLetter = colString(s, 10)
            let isDirector = colBool(s, 11)
            let nicMethod = colString(s, 12)
            let slFlag = colBool(s, 13)
            let slPlanRaw = colString(s, 14)
            let postgradLoan = colBool(s, 15)
            let payMethod = colString(s, 16)
            let fallbackPay = colPence(s, 17)
            let fallbackTax = colPence(s, 18)

            let paye = payeMap[ptrId] ?? payeMap[empId]
            let nic = nicMap[ptrId] ?? nicMap[empId]
            let sl = slMap[ptrId] ?? slMap[empId]

            if niLetter.isEmpty, let mergedLetter = nic?.niLetter, !mergedLetter.isEmpty {
                niLetter = mergedLetter
            }

            let studentLoanPlan = (slFlag || !slPlanRaw.isEmpty) ? slPlanRaw : ""

            employees.append(
                ImportedEmployee(
                    id: empId,
                    employerId: employerId,
                    payrollId: payrollId,
                    title: title,
                    forename: forename,
                    surname: surname,
                    nino: nino,
                    taxCode: taxCode.isEmpty ? "1257L" : taxCode,
                    w1m1: w1m1,
                    niLetter: niLetter.isEmpty ? "A" : niLetter,
                    isDirector: isDirector,
                    nicMethod: nicMethod,
                    studentLoanPlan: studentLoanPlan,
                    postgradLoan: postgradLoan,
                    payMethod: payMethod.isEmpty ? "M1" : payMethod,
                    ytdPayPence: paye?.payPence ?? fallbackPay,
                    ytdTaxPence: paye?.taxPence ?? fallbackTax,
                    ytdNiPayPence: nic?.niPayPence ?? 0,
                    ytdEeNiPence: nic?.eeNiPence ?? 0,
                    ytdErNiPence: nic?.erNiPence ?? 0,
                    ytdStudentLoanPence: sl?.slPence ?? 0,
                    ytdPostgradLoanPence: sl?.pglPence ?? 0,
                    ytdPensionPaidPence: sl?.pensionPaidPence ?? 0,
                    ytdPensionNotPaidPence: sl?.pensionNotPaidPence ?? 0,
                    suggestedGrossPayPence: nil
                )
            )
        }
        return employees
    }
}

// MARK: - Realistic Sample Company (3 UK Employees for Instant Evaluation)

public enum SampleCompany {
    public static func snapshot() -> PayrollSnapshot {
        let employer = ImportedEmployer(
            id: 1,
            name: "Albion Precision Engineering Ltd",
            payeRef: "120/AB48291",
            accountsOfficeRef: "120PA00048291",
            saUtr: "",
            coTaxRef: "4829104829",
            address1: "14 St Ann's Square",
            address2: "Manchester",
            address3: "Greater Manchester",
            address4: "",
            postcode: "M2 7HQ",
            taxYear: 2026,
            employerNics: true
        )

        // Employee 1: rUK monthly (£3,500/mo HMRC worked example, Month 2 YTD accumulated)
        let emp1 = ImportedEmployee(
            id: 101,
            employerId: 1,
            payrollId: "EMP001",
            title: "Mr",
            forename: "Alex",
            surname: "Carter",
            nino: "QQ123456C",
            taxCode: "1257L",
            w1m1: false,
            niLetter: "A",
            isDirector: false,
            nicMethod: "",
            studentLoanPlan: "02",
            postgradLoan: false,
            payMethod: "M1",
            ytdPayPence: 700_000,       // 2 months @ £3,500.00
            ytdTaxPence: 98_100,        // 2 months @ £490.50
            ytdNiPayPence: 700_000,
            ytdEeNiPence: 39_232,       // 2 months @ £196.16
            ytdErNiPence: 92_490,       // 2 months @ £462.45
            ytdStudentLoanPence: 18_800,// 2 months @ £94.00
            ytdPostgradLoanPence: 0,
            ytdPensionPaidPence: 0,
            ytdPensionNotPaidPence: 23_840, // 2 months @ £119.20
            suggestedGrossPayPence: 350_000
        )

        // Employee 2: Scottish higher-rate monthly (£5,500/mo, S1257L, Plan 4, Month 2 YTD)
        let emp2 = ImportedEmployee(
            id: 102,
            employerId: 1,
            payrollId: "EMP002",
            title: "Ms",
            forename: "Fiona",
            surname: "MacLeod",
            nino: "AB987654D",
            taxCode: "S1257L",
            w1m1: false,
            niLetter: "A",
            isDirector: false,
            nicMethod: "",
            studentLoanPlan: "04",
            postgradLoan: false,
            payMethod: "M1",
            ytdPayPence: 1_100_000,     // 2 months @ £5,500.00
            ytdTaxPence: 263_482,       // 2 months SRIT
            ytdNiPayPence: 1_100_000,
            ytdEeNiPence: 55_500,       // 2 months @ £277.50
            ytdErNiPence: 152_490,      // 2 months @ £762.45
            ytdStudentLoanPence: 48_200,
            ytdPostgradLoanPence: 0,
            ytdPensionPaidPence: 0,
            ytdPensionNotPaidPence: 29_352,
            suggestedGrossPayPence: 550_000
        )

        // Employee 3: Under-21 Category M (£2,600/mo, £0 Employer NI below UST, Month 2 YTD)
        let emp3 = ImportedEmployee(
            id: 103,
            employerId: 1,
            payrollId: "EMP003",
            title: "Mr",
            forename: "Liam",
            surname: "O'Connor",
            nino: "CD456789A",
            taxCode: "1257L",
            w1m1: false,
            niLetter: "M",
            isDirector: false,
            nicMethod: "",
            studentLoanPlan: "",
            postgradLoan: false,
            payMethod: "M1",
            ytdPayPence: 520_000,       // 2 months @ £2,600.00
            ytdTaxPence: 62_100,        // 2 months @ £310.50
            ytdNiPayPence: 520_000,
            ytdEeNiPence: 24_832,       // 2 months @ £124.16
            ytdErNiPence: 0,            // Cat M below UST: £0.00 ER NI
            ytdStudentLoanPence: 0,
            ytdPostgradLoanPence: 0,
            ytdPensionPaidPence: 0,
            ytdPensionNotPaidPence: 16_640,
            suggestedGrossPayPence: 260_000
        )

        return PayrollSnapshot(
            sourcePath: "Sample Company (In-Memory)",
            sourceLabel: "Sample Company",
            isSampleData: true,
            readOnly: true,
            employers: [employer],
            employees: [emp1, emp2, emp3]
        )
    }
}

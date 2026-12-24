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
    ///
    /// Performance design: one `LEFT JOIN` pass over employee + YTD tables (no per-table dictionaries),
    /// ASCII money text parsed straight from SQLite's UTF-8 buffer into integer pence (no `String`/`Decimal`),
    /// pre-sized result array, memory-mapped read-only page access.
    public static func importDatabase(at path: String) throws -> PayrollSnapshot {
        guard FileManager.default.fileExists(atPath: path) else {
            throw HmrcImportError.fileNotFound(path)
        }

        var db: OpaquePointer?
        let openRc = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        guard openRc == SQLITE_OK, let handle = db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3 error \(openRc)"
            if let db { sqlite3_close(db) }
            throw HmrcImportError.openFailed(msg)
        }
        defer { sqlite3_close(handle) }

        // Belt-and-braces: `query_only` rejects any write; temp tables/sorter stay in RAM; mmap is read-only here.
        _ = sqlite3_exec(
            handle,
            "PRAGMA query_only = ON; PRAGMA temp_store = MEMORY; PRAGMA mmap_size = 268435456; PRAGMA cache_size = -16384;",
            nil, nil, nil
        )

        let tables = try tableNames(db: handle)
        let employers = try readEmployers(db: handle, tables: tables)
        let employees = try readEmployees(db: handle, tables: tables)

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

    private static func tableNames(db: OpaquePointer) throws -> Set<String> {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type = 'table'", -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            throw HmrcImportError.queryFailed(sqliteError(db))
        }
        defer { sqlite3_finalize(s) }
        var names = Set<String>()
        while sqlite3_step(s) == SQLITE_ROW {
            names.insert(colString(s, 0))
        }
        return names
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

    private enum PenceParse {
        case value(Int64)
        case invalid
        case needsSlowPath
    }

    /// Direct ASCII money-text -> integer pence. Mirrors `MoneyFormat.parsePoundsToPence` exactly
    /// (trim, drop spaces/commas, optional sign, <=2dp with half-up on the 3rd digit, overflow => invalid).
    private static func parsePenceASCII(_ p: UnsafePointer<UInt8>, _ n: Int) -> PenceParse {
        var lo = 0
        var hi = n
        for i in 0..<n where p[i] >= 0x80 || p[i] == 0 { return .needsSlowPath }
        while lo < hi && (p[lo] == 32 || (p[lo] >= 9 && p[lo] <= 13)) { lo += 1 }
        while hi > lo && (p[hi - 1] == 32 || (p[hi - 1] >= 9 && p[hi - 1] <= 13)) { hi -= 1 }

        var first = true
        var neg = false
        var afterSign = false
        var dotSeen = false
        var wholeCount = 0
        var fracCount = 0
        var whole: Int64 = 0
        var d0: Int64 = 0
        var d1: Int64 = 0
        var d2: Int64 = 0

        var i = lo
        while i < hi {
            let b = p[i]
            i += 1
            if b == 44 || b == 32 { continue }
            if first {
                first = false
                if b == 45 { neg = true; continue }
                if b == 43 { continue }
            }
            afterSign = true
            if b == 46 {
                if dotSeen { return .invalid }
                dotSeen = true
                continue
            }
            guard b >= 48 && b <= 57 else { return .invalid }
            let digit = Int64(b - 48)
            if !dotSeen {
                let (mul, o1) = whole.multipliedReportingOverflow(by: 10)
                if o1 { return .invalid }
                let (add, o2) = mul.addingReportingOverflow(digit)
                if o2 { return .invalid }
                whole = add
                wholeCount += 1
            } else {
                if fracCount == 0 { d0 = digit } else if fracCount == 1 { d1 = digit } else if fracCount == 2 { d2 = digit }
                fracCount += 1
            }
        }
        guard afterSign, wholeCount > 0 || fracCount > 0 else { return .invalid }

        var penceFrac = d0 * 10 + d1
        if fracCount >= 3 && d2 >= 5 { penceFrac += 1 }
        let (basePence, o3) = whole.multipliedReportingOverflow(by: 100)
        if o3 { return .invalid }
        let (total, o4) = basePence.addingReportingOverflow(penceFrac)
        if o4 { return .invalid }
        return .value(neg ? -total : total)
    }

    private static func colPence(_ stmt: OpaquePointer, _ idx: Int32) -> Int64 {
        switch sqlite3_column_type(stmt, idx) {
        case SQLITE_INTEGER:
            return sqlite3_column_int64(stmt, idx) * 100
        case SQLITE_TEXT:
            guard let ptr = sqlite3_column_text(stmt, idx) else { return 0 }
            switch parsePenceASCII(ptr, Int(sqlite3_column_bytes(stmt, idx))) {
            case .value(let v): return v
            case .invalid: return 0
            case .needsSlowPath: return MoneyFormat.parsePoundsToPence(colString(stmt, idx)) ?? 0
            }
        case SQLITE_FLOAT:
            let raw = sqlite3_column_double(stmt, idx)
            // Exact fast path for whole-penny values (all real payroll money). Sub-penny doubles keep the
            // original Decimal rounding semantics.
            let scaled = raw * 100
            if scaled.isFinite && abs(scaled) < 9e15 {
                let r = scaled.rounded(.toNearestOrAwayFromZero)
                if abs(scaled - r) < 1e-6 { return Int64(r) }
            }
            let dec = Decimal(raw) * 100
            var rounded = Decimal()
            var mutable = dec
            NSDecimalRound(&rounded, &mutable, 0, .plain)
            return NSDecimalNumber(decimal: rounded).int64Value
        default:
            return 0
        }
    }

    private static func readEmployers(db: OpaquePointer, tables: Set<String>) throws -> [ImportedEmployer] {
        guard tables.contains("bptrti_employer") else { return [] }

        let hasR26 = tables.contains("employers_r26_employer")
        let hasShared = tables.contains("bpt_shared_employerpcd")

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

    /// One employee under construction while the joined rows stream past (NIC YTD can contribute several rows).
    private struct PendingEmployee {
        var id: Int64
        var employerId: Int64
        var payrollId: String
        var title: String
        var forename: String
        var surname: String
        var nino: String
        var taxCode: String
        var w1m1: Bool
        var niLetter: String
        var isDirector: Bool
        var nicMethod: String
        var studentLoanPlan: String
        var postgradLoan: Bool
        var payMethod: String
        var ytdPay: Int64
        var ytdTax: Int64
        var ytdNiPay: Int64 = 0
        var ytdEeNi: Int64 = 0
        var ytdErNi: Int64 = 0
        var ytdSl: Int64
        var ytdPgl: Int64
        var ytdPenPaid: Int64
        var ytdPenNotPaid: Int64
        var nicLetter: String = ""
        var nicLetterRowId: Int64?
        var payeRowId: Int64?
        var slRowId: Int64?
        var nicFirstRowId: Int64?
        var nicMoreRowIds: [Int64] = []

        /// Joined rows repeat when a YTD table has duplicate rows; each NIC row must be summed exactly once.
        mutating func claimNicRow(_ rowId: Int64) -> Bool {
            if nicFirstRowId == nil { nicFirstRowId = rowId; return true }
            if nicFirstRowId == rowId || nicMoreRowIds.contains(rowId) { return false }
            nicMoreRowIds.append(rowId)
            return true
        }

        func finish() -> ImportedEmployee {
            let letter = niLetter.isEmpty && !nicLetter.isEmpty ? nicLetter : niLetter
            return ImportedEmployee(
                id: id,
                employerId: employerId,
                payrollId: payrollId,
                title: title,
                forename: forename,
                surname: surname,
                nino: nino,
                taxCode: taxCode.isEmpty ? "1257L" : taxCode,
                w1m1: w1m1,
                niLetter: letter.isEmpty ? "A" : letter,
                isDirector: isDirector,
                nicMethod: nicMethod,
                studentLoanPlan: studentLoanPlan,
                postgradLoan: postgradLoan,
                payMethod: payMethod.isEmpty ? "M1" : payMethod,
                ytdPayPence: ytdPay,
                ytdTaxPence: ytdTax,
                ytdNiPayPence: ytdNiPay,
                ytdEeNiPence: ytdEeNi,
                ytdErNiPence: ytdErNi,
                ytdStudentLoanPence: ytdSl,
                ytdPostgradLoanPence: ytdPgl,
                ytdPensionPaidPence: ytdPenPaid,
                ytdPensionNotPaidPence: ytdPenNotPaid,
                suggestedGrossPayPence: nil
            )
        }
    }

    private static func readEmployees(db: OpaquePointer, tables: Set<String>) throws -> [ImportedEmployee] {
        guard tables.contains("bptrti_employee"),
              tables.contains("employees_r26_employeepayrolled")
        else { return [] }

        let hasShared = tables.contains("bpt_shared_employeepayrolledpcd")
        let hasPaye = tables.contains("employee_ytd_data_r26_payeytd")
        let hasNic = tables.contains("employee_ytd_data_r26_nicytd")
        let hasSl = tables.contains("employee_ytd_data_r26_slytd")

        // YTD rows are keyed by the PCD pointer id first, then by the bare employee id (legacy fallback).
        // Both lookups are plain indexed LEFT JOINs (no derived tables, no per-table dictionaries).
        // Duplicate YTD rows are resolved while streaming: PAYE/SL "last id wins", NIC rows are summed.
        // When every shared row maps an employee to itself (the real HMRC layout), a single key (e.id) is enough:
        // simpler plan, one auto-index instead of two.
        let twoKeys = hasShared && !sharedKeysAreIdentity(db: db)
        func ytdJoin(_ table: String, _ alias: String) -> String {
            if twoKeys {
                return " LEFT JOIN \(table) \(alias)1 ON \(alias)1.employee_id = p.employee_ptr_id"
                    + " LEFT JOIN \(table) \(alias)2 ON \(alias)2.employee_id = e.id AND \(alias)1.id IS NULL"
            }
            return " LEFT JOIN \(table) \(alias)1 ON \(alias)1.employee_id = e.id"
        }
        func col(_ alias: String, _ name: String) -> String {
            twoKeys ? "COALESCE(\(alias)1.\(name), \(alias)2.\(name))" : "\(alias)1.\(name)"
        }

        var joins = ""
        var ytdCols = ""

        if hasNic { joins += ytdJoin("employee_ytd_data_r26_nicytd", "n") }
        if hasPaye { joins += ytdJoin("employee_ytd_data_r26_payeytd", "pa") }
        if hasSl { joins += ytdJoin("employee_ytd_data_r26_slytd", "sl") }
        if hasPaye {
            ytdCols += ", \(col("pa", "id")), \(col("pa", "totalpayinthisemployment")), \(col("pa", "totaltaxinthisemployment"))"
        } else {
            ytdCols += ", NULL, NULL, NULL"
        }
        if hasSl {
            ytdCols += ", \(col("sl", "id")), \(col("sl", "studentloandeductionytd")), \(col("sl", "postgradloandeductionytd")), \(col("sl", "pensioncontribpaidytd")), \(col("sl", "pensioncontribnotpaidytd"))"
        } else {
            ytdCols += ", NULL, NULL, NULL, NULL, NULL"
        }
        if hasNic {
            ytdCols += ", \(col("n", "id")), \(col("n", "niletter")), \(col("n", "payfornicsytd")), \(col("n", "employeescontributionsytd")), \(col("n", "employerscontributionsytd"))"
        } else {
            ytdCols += ", NULL, NULL, NULL, NULL, NULL"
        }

        let ptr = twoKeys ? "COALESCE(p.employee_ptr_id, e.id)" : "e.id"
        let ninoExpr = hasShared ? "COALESCE(p.nino, '')" : "''"
        let sharedJoin = hasShared ? " LEFT JOIN bpt_shared_employeepayrolledpcd p ON p.bptrti_employee_id = e.id" : ""

        let sql = """
        SELECT e.id, e.employer_id,
               COALESCE(r.payrollid, ''), COALESCE(r.title, ''), COALESCE(r.forename, ''), COALESCE(r.surname, ''),
               \(ninoExpr),
               COALESCE(NULLIF(r.taxcodeinuse, ''), COALESCE(r.taxcode, '')),
               COALESCE(r.currentwk1mth1, COALESCE(r.wk1mth1, 0)),
               COALESCE(r.niletter, ''), COALESCE(r.actualdirector, 0), COALESCE(r.nicmethod, ''),
               COALESCE(r.studentloan, 0), COALESCE(r.studentloanplantype, ''),
               COALESCE(r.postgradloan, 0), COALESCE(r.paymethod, ''),
               r.totalpaytodate, r.totaltaxtodate\(ytdCols)
        FROM bptrti_employee e\(sharedJoin)
        INNER JOIN employees_r26_employeepayrolled r ON r.employeepayrolledpcd_ptr_id = \(ptr)\(joins)
        ORDER BY e.id
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            throw HmrcImportError.queryFailed(sqliteError(db))
        }
        defer { sqlite3_finalize(s) }

        var employees: [ImportedEmployee] = []
        employees.reserveCapacity(rowCountHint(db: db))

        var current: PendingEmployee?

        while sqlite3_step(s) == SQLITE_ROW {
            let empId = colInt64(s, 0)

            if current?.id != empId {
                if let done = current { employees.append(done.finish()) }

                let slFlag = colBool(s, 12)
                let slPlanRaw = colString(s, 13)

                current = PendingEmployee(
                    id: empId,
                    employerId: colInt64(s, 1),
                    payrollId: colString(s, 2),
                    title: colString(s, 3),
                    forename: colString(s, 4),
                    surname: colString(s, 5),
                    nino: colString(s, 6),
                    taxCode: colString(s, 7),
                    w1m1: colBool(s, 8),
                    niLetter: colString(s, 9),
                    isDirector: colBool(s, 10),
                    nicMethod: colString(s, 11),
                    studentLoanPlan: (slFlag || !slPlanRaw.isEmpty) ? slPlanRaw : "",
                    postgradLoan: colBool(s, 14),
                    payMethod: colString(s, 15),
                    ytdPay: colPence(s, 16), // fallback until a PAYE YTD row is seen
                    ytdTax: colPence(s, 17),
                    ytdSl: 0,
                    ytdPgl: 0,
                    ytdPenPaid: 0,
                    ytdPenNotPaid: 0
                )
            }

            // PAYE YTD: last row (highest id) wins.
            if sqlite3_column_type(s, 18) != SQLITE_NULL {
                let rowId = sqlite3_column_int64(s, 18)
                if current!.payeRowId == nil || rowId > current!.payeRowId! {
                    current!.payeRowId = rowId
                    current!.ytdPay = colPence(s, 19)
                    current!.ytdTax = colPence(s, 20)
                }
            }
            // Student loan / pension YTD: last row (highest id) wins.
            if sqlite3_column_type(s, 21) != SQLITE_NULL {
                let rowId = sqlite3_column_int64(s, 21)
                if current!.slRowId == nil || rowId > current!.slRowId! {
                    current!.slRowId = rowId
                    current!.ytdSl = colPence(s, 22)
                    current!.ytdPgl = colPence(s, 23)
                    current!.ytdPenPaid = colPence(s, 24)
                    current!.ytdPenNotPaid = colPence(s, 25)
                }
            }
            // NIC YTD: every distinct row is summed; the non-empty letter from the highest row id wins.
            if sqlite3_column_type(s, 26) != SQLITE_NULL {
                let rowId = sqlite3_column_int64(s, 26)
                if current!.claimNicRow(rowId) {
                    let letter = colString(s, 27)
                    if !letter.isEmpty, current!.nicLetterRowId == nil || rowId > current!.nicLetterRowId! {
                        current!.nicLetter = letter
                        current!.nicLetterRowId = rowId
                    }
                    current!.ytdNiPay += colPence(s, 28)
                    current!.ytdEeNi += colPence(s, 29)
                    current!.ytdErNi += colPence(s, 30)
                }
            }
        }
        if let done = current { employees.append(done.finish()) }
        return employees
    }

    private static func sharedKeysAreIdentity(db: OpaquePointer) -> Bool {
        var stmt: OpaquePointer?
        let sql = "SELECT 1 FROM bpt_shared_employeepayrolledpcd WHERE employee_ptr_id IS NOT bptrti_employee_id LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return false }
        defer { sqlite3_finalize(s) }
        return sqlite3_step(s) == SQLITE_DONE
    }

    private static func rowCountHint(db: OpaquePointer) -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM bptrti_employee", -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return 0 }
        defer { sqlite3_finalize(s) }
        return sqlite3_step(s) == SQLITE_ROW ? Int(sqlite3_column_int64(s, 0)) : 0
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

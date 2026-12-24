# Clean-Room Native macOS PAYE RTI Rewrite Plan

Status: **Planning / Awaiting HMRC Vendor ID & 2026-27 Technical Pack**

While **Basic PAYE Launcher** fixes HMRC's broken macOS shell today with zero risk to existing payroll data, HMRC's underlying backend (`rti.app`) still runs Python 2.7.16 (EOL 2020) and Django 1.6 under Rosetta 2 — and Apple has already signalled the eventual end of Rosetta 2 x86_64 emulation.

This document outlines the architecture for a **clean-room, open-source, HMRC-recognised native macOS PAYE RTI app** written in **Blood** (or SwiftUI + Blood core) with one-click import from existing `~/HMRC/payetools-rti/sqlite3.db` databases.

---

## 1. Prerequisites Before Live Submissions

1. **HMRC 4-digit Vendor ID** — registered via `SDSTeam@hmrc.gov.uk` (never reuse HMRC's `9205`).
2. **HMRC PAYE RTI Technical Pack (2026-27 & 2027-28)** — official XML schemas (`FullPaymentSubmission-2027-v1-0`, `EmployerPaymentSummary-2027-v1-0`, `NINOverificationRequest-v1-2`), Business Validation Rules (BVR), and ETS test credentials.
3. **HMRC PAYE Recognition** — pass all required ETS/Test-in-Live calculation and submission scenarios before enabling live production submissions.

---

## 2. Target Architecture

### Core Engine (`blood` library — zero runtime dependencies, `arm64` native)
- **Exact Money Arithmetic (`pkg/decimal`):** All PAYE, NI, Student Loan, Postgrad Loan, and Statutory Pay calculations use deterministic `Decimal` math (never floating point).
- **Storage (`pkg/bsqlite`):** Single normalized SQLite 3 database (~15–20 tables instead of HMRC's 674 per-year cloned tables) with WAL mode and automatic timestamped `.bak` snapshots.
- **RTI XML & IRmark (`pkg/xml` + `std.bytes.Bytes`):**
  - GovTalk v2.0 envelope + RTI `<IRheader>` + `<FullPaymentSubmission>` / `<EmployerPaymentSummary>` / `<NINOverificationRequest>`.
  - Canonical XML (C14N) of `<Body>` (excluding `<IRmark>`) → SHA-1 → Base64 `<IRmark Type="generic">` (and Base32 receipt display).
- **Production HTTPS Transport:** Route all HMRC Transaction Engine traffic (`https://transaction-engine.tax.service.gov.uk/submission` and ETS test endpoint) through Apple's native **`NSURLSession` / `Security.framework`** (never pre-alpha TLS).
- **Credentials:** Never store Government Gateway credentials in SQLite; keep strictly in memory per submission (or optional macOS Keychain opt-in via `Security.framework`).

### Native macOS UI
- **Option A (Blood `pkg/ui`):** Pure Blood GPU-rendered Metal UI (~1.5 MB binary, zero external frameworks).
- **Option B (SwiftUI frontend + Blood staticlib core):** Native macOS SwiftUI sidebar/tables/forms/printing/PDF payslips calling into the verified Blood payroll engine via C ABI (`blood build --emit staticlib`).

---

## 3. One-Click Importer from HMRC Basic PAYE Tools (`~/HMRC/payetools-rti/sqlite3.db`)

HMRC's `sqlite3.db` is plain unencrypted SQLite 3.51.2. A read-only importer (never mutating HMRC's file) maps the verified 2026-27 tables directly:

| Domain | HMRC `sqlite3.db` Source Tables (2026-27) | Key Fields to Import |
|---|---|---|
| **Employer** | `bptrti_employer` + `employers_r26_employer` | `name`, `payeref`, `accountsofficeref`, `cotaxref`, `sautr`, `econ`, `address1..4`, `postcode`, `employernics` |
| **Employees** | `bptrti_employee` + `employees_r26_employeepayrolled` | `payrollid`, `title`, `forename`, `forename2`, `surname`, `gender`, `address1..4`, `postcode`, `taxcodeinuse`, `wk1mth1`, `niletter`, `nicmethod`, `actualdirector`, `dateappointed`, `paymethod`, `hoursworked`, `studentloan`, `studentloanplantype`, `postgradloan`, `off_payroll`, `irregularemploymentindicator` |
| **Tax Code History** | `employees_r26_taxdetails` | `employee_id`, `dateappliesfrom`, `taxcode`, `wk1mth1`, `previouspay`, `previoustax` |
| **PAYE YTD** | `employee_ytd_data_r26_payeytd` | `previouspay`, `previoustax`, `totalpayinthisemployment`, `totaltaxinthisemployment` |
| **NI YTD (all bands)** | `employee_ytd_data_r26_nicytd` | `niletter`, `payfornicsytd`, `employeescontributionsytd`, `employerscontributionsytd`, `lelytd`, `ptytd`, `stytd`, `uelytd`, `ustytd`, `austytd`, `vustytd`, `fustytd`, `izustytd` |
| **Loans & Statutory YTD** | `employee_ytd_data_r26_slytd` | `studentloandeductionytd`, `postgradloandeductionytd`, `sspytd`, `smpytd`, `sppytd`, `sapytd`, `shppytd`, `spbpytd`, `spbpnireytd`, `sncpytd`, `pensioncontribpaidytd`, `pensioncontribnotpaidytd`, `benefitstaxedviapayrollytd` |
| **Employment Allowance** | `employment_allowance_r26_employmentallowancechange` | EA eligibility & claim history |

---

## 4. Phased Build Milestones

1. **Milestone 1 — Read-only `sqlite3.db` Inspector & Importer:** Read any `~/HMRC/payetools-rti/sqlite3.db` (or `.bak` zip), display employers, employees, and 2026-27 YTD figures cleanly in a native window.
2. **Milestone 2 — Verified 2026-27 Calculation Engine:** Implement PAYE (rUK, Scottish SRIT, Welsh WRIT, cumulative & W1/M1, 50% regulatory limit), Class 1 NI (all 17 categories + director annual/alternative methods), Student Loans (Plans 1/2/4/5) + Postgrad Loan, and Employment Allowance — verified 100% against HMRC's official test vectors (and cross-checked against `rti.app` outputs).
3. **Milestone 3 — Statutory Pay & Payslip PDF:** SSP (including April 2026 SSP2 rules), SMP/SPP/SAP/ShPP/SPBP/SNCP, plus crisp native CoreGraphics/WebKit PDF generation for payslips, P45, and P60.
4. **Milestone 4 — GovTalk v2.0 RTI Submission & ETS Certification:** FPS/EPS/NVR XML builder, C14N/SHA-1 IRmark, poll/acknowledgement/delete loop over `NSURLSession`, pass HMRC ETS scenarios, and apply for official PAYE Recognition.

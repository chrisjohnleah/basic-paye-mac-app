import Foundation

// MARK: - RTI FPS XML Metadata

public struct FpsEmployerInfo: Equatable, Sendable {
    public var taxOfficeNumber: String
    public var taxOfficeReference: String
    public var accountsOfficeRef: String
    public var employerName: String
    public var addressLine: String
    public var periodEndDate: String

    public init(
        taxOfficeNumber: String = "120",
        taxOfficeReference: String = "AB12345",
        accountsOfficeRef: String = "120PA00012345",
        employerName: String = "Albion Precision Engineering Ltd",
        addressLine: String = "14 St Ann's Square, Manchester, M2 7HQ",
        periodEndDate: String = TaxYear2026.endDate
    ) {
        self.taxOfficeNumber = taxOfficeNumber
        self.taxOfficeReference = taxOfficeReference
        self.accountsOfficeRef = accountsOfficeRef
        self.employerName = employerName
        self.addressLine = addressLine
        self.periodEndDate = periodEndDate
    }

    public var payeReference: String {
        "\(taxOfficeNumber)/\(taxOfficeReference)"
    }
}

public struct FpsEmployeeInfo: Equatable, Sendable {
    public var payrollId: String
    public var nino: String
    public var title: String
    public var forename: String
    public var surname: String
    public var dob: String
    public var gender: String
    public var paymentDate: String
    public var hoursWorked: String

    public init(
        payrollId: String = "EMP001",
        nino: String = "QQ123456C",
        title: String = "Mr",
        forename: String = "Alex",
        surname: String = "Carter",
        dob: String = "1990-05-15",
        gender: String = "M",
        paymentDate: String = "2026-04-30",
        hoursWorked: String = "C"
    ) {
        self.payrollId = payrollId
        self.nino = nino
        self.title = title
        self.forename = forename
        self.surname = surname
        self.dob = dob
        self.gender = gender
        self.paymentDate = paymentDate
        self.hoursWorked = hoursWorked
    }

    public var fullName: String {
        [title, forename, surname]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

// MARK: - GovTalk v2.0 + HMRC FullPaymentSubmission-2027-v1-0 Generator

public enum RtiXmlGenerator {
    public static func splitPayeRef(_ payeRef: String) -> (String, String) {
        let trimmed = payeRef.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 2 {
            return (
                parts[0].trimmingCharacters(in: .whitespacesAndNewlines),
                parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return ("", trimmed)
    }

    /// Fast UTF-8 XML escaping: returns the original string untouched (no copy, no allocation) when it has no special bytes.
    public static func escapeText(_ raw: String) -> String {
        escape(raw, attribute: false)
    }

    public static func escapeAttr(_ raw: String) -> String {
        escape(raw, attribute: true)
    }

    @inline(__always)
    private static func needsEscape(_ b: UInt8, attribute: Bool) -> Bool {
        b == 38 || b == 60 || b == 62 || (attribute && (b == 34 || b == 39))
    }

    private static func escape(_ raw: String, attribute: Bool) -> String {
        var clean = true
        for b in raw.utf8 where needsEscape(b, attribute: attribute) {
            clean = false
            break
        }
        if clean { return raw }
        var buf = XmlBuffer(capacity: raw.utf8.count + 16)
        buf.appendEscaped(raw, attribute: attribute)
        return buf.makeString()
    }

    /// Pre-reserved UTF-8 output buffer: static markup is appended as raw bytes, values are escaped/formatted in place.
    private struct XmlBuffer {
        var bytes: [UInt8]

        init(capacity: Int) {
            bytes = []
            bytes.reserveCapacity(capacity)
        }

        @inline(__always)
        mutating func raw(_ s: StaticString) {
            s.withUTF8Buffer { bytes.append(contentsOf: $0) }
        }

        @inline(__always)
        mutating func string(_ s: String) {
            bytes.append(contentsOf: s.utf8)
        }

        @inline(__always)
        mutating func appendEscaped(_ s: String, attribute: Bool) {
            let handled: Void? = s.utf8.withContiguousStorageIfAvailable { buf in
                var runStart = 0
                var i = 0
                let n = buf.count
                while i < n {
                    let b = buf[i]
                    if RtiXmlGenerator.needsEscape(b, attribute: attribute) {
                        if i > runStart { bytes.append(contentsOf: UnsafeBufferPointer(rebasing: buf[runStart..<i])) }
                        appendReplacement(b)
                        runStart = i + 1
                    }
                    i += 1
                }
                if n > runStart { bytes.append(contentsOf: UnsafeBufferPointer(rebasing: buf[runStart..<n])) }
            }
            if handled == nil {
                for b in s.utf8 {
                    if RtiXmlGenerator.needsEscape(b, attribute: attribute) {
                        appendReplacement(b)
                    } else {
                        bytes.append(b)
                    }
                }
            }
        }

        @inline(__always)
        private mutating func appendReplacement(_ b: UInt8) {
            switch b {
            case 38: raw("&amp;")
            case 60: raw("&lt;")
            case 62: raw("&gt;")
            case 34: raw("&quot;")
            default: raw("&apos;")
            }
        }

        /// `<open>escaped value</close>` where `open`/`close` carry their own indentation / newline.
        @inline(__always)
        mutating func text(_ open: StaticString, _ value: String, _ close: StaticString) {
            raw(open)
            appendEscaped(value, attribute: false)
            raw(close)
        }

        @inline(__always)
        mutating func money(_ open: StaticString, _ pence: Int64, _ close: StaticString) {
            raw(open)
            appendPence(pence)
            raw(close)
        }

        mutating func appendPence(_ v: Int64) {
            let absVal = v.magnitude
            let pounds = absVal / 100
            let rem = UInt8(truncatingIfNeeded: absVal % 100)
            if v < 0 { bytes.append(45) }
            appendUnsigned(pounds)
            bytes.append(46)
            bytes.append(48 &+ rem / 10)
            bytes.append(48 &+ rem % 10)
        }

        mutating func appendInt(_ v: Int64) {
            if v < 0 { bytes.append(45) }
            appendUnsigned(v.magnitude)
        }

        @inline(__always)
        private mutating func appendUnsigned(_ value: UInt64) {
            var div: UInt64 = 1
            while value / div >= 10 { div *= 10 }
            while div > 0 {
                bytes.append(48 &+ UInt8(truncatingIfNeeded: (value / div) % 10))
                div /= 10
            }
        }

        func makeString() -> String {
            String(decoding: bytes, as: UTF8.self)
        }
    }

    /// Render a well-formed GovTalk v2.0 + HMRC `FullPaymentSubmission-2027-v1-0` XML preview document.
    public static func renderFpsPreviewXml(
        employer: FpsEmployerInfo,
        employee: FpsEmployeeInfo,
        input: PayslipInput,
        result: PayslipResult
    ) -> String {
        let ytdTaxableAfter = input.ytdTaxablePayPence + result.taxablePayPence
        let ytdTaxAfter = input.ytdTaxPaidPence + result.payeTaxPence
        let ytdNiPayAfter = input.ytdNiPayPence + result.grossPayPence
        let ytdEeNiAfter = input.ytdEeNiPence + result.employeeNiPence
        let ytdErNiAfter = input.ytdErNiPence + result.employerNiPence
        let totalNiInPd = result.employeeNiPence + result.employerNiPence
        let totalNiYtd = ytdEeNiAfter + ytdErNiAfter

        var o = XmlBuffer(capacity: 4096)

        o.raw("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!-- ")
        o.string(TaxYear2026.previewVendorNote)
        o.raw(": Preview only — awaiting HMRC 4-digit Vendor ID and ETS certification -->\n<GovTalkMessage xmlns=\"")
        o.appendEscaped(TaxYear2026.govTalkNamespace, attribute: true)
        o.raw("\">\n")

        o.raw("""
          <EnvelopeVersion>2.0</EnvelopeVersion>
          <Header>
            <MessageDetails>
              <Class>HMRC-PAYE-RTI-FPS</Class>
              <Qualifier>request</Qualifier>
              <Function>submit</Function>
              <CorrelationID></CorrelationID>
              <Transformation>XML</Transformation>
              <GatewayTest>1</GatewayTest>
            </MessageDetails>
            <SenderDetails>
              <!-- Credentials intentionally omitted in preview mode -->
            </SenderDetails>
          </Header>
          <GovTalkDetails>
            <Keys>
              <Key Type="TaxOfficeNumber">
        """)
        // (the multi-line literal above ends mid-element; the value follows)
        o.appendEscaped(employer.taxOfficeNumber, attribute: false)
        o.raw("</Key>\n      <Key Type=\"TaxOfficeReference\">")
        o.appendEscaped(employer.taxOfficeReference, attribute: false)
        o.raw("</Key>\n    </Keys>\n    <TargetDetails>\n      <Organisation>HMRC</Organisation>\n    </TargetDetails>\n    <ChannelRouting>\n      <Channel>\n")
        o.text("        <URI>", TaxYear2026.previewVendorID, "</URI>\n")
        o.text("        <Product>", TaxYear2026.previewProductName, "</Product>\n")
        o.text("        <Version>", TaxYear2026.previewProductVersion, "</Version>\n")
        o.raw("      </Channel>\n")
        o.text("      <VendorID>", TaxYear2026.previewVendorID, "</VendorID>\n")
        o.raw("    </ChannelRouting>\n  </GovTalkDetails>\n  <Body>\n    <IRenvelope xmlns=\"")
        o.appendEscaped(TaxYear2026.fpsNamespace, attribute: true)
        o.raw("\">\n      <IRheader>\n        <Keys>\n          <Key Type=\"TaxOfficeNumber\">")
        o.appendEscaped(employer.taxOfficeNumber, attribute: false)
        o.raw("</Key>\n          <Key Type=\"TaxOfficeReference\">")
        o.appendEscaped(employer.taxOfficeReference, attribute: false)
        o.raw("</Key>\n        </Keys>\n")
        o.text("        <PeriodEnd>", employer.periodEndDate, "</PeriodEnd>\n")
        o.raw("        <DefaultCurrency>GBP</DefaultCurrency>\n        <Manifest>\n          <Contains>\n            <Reference>\n")
        o.text("              <Namespace>", TaxYear2026.fpsNamespace, "</Namespace>\n")
        o.text("              <SchemaVersion>", TaxYear2026.fpsSchemaVersion, "</SchemaVersion>\n")
        o.raw("              <TopElementName>FullPaymentSubmission</TopElementName>\n            </Reference>\n          </Contains>\n        </Manifest>\n")
        o.raw("        <IRmark Type=\"generic\">PREVIEW-IRMARK-NOT-SUBMITTED</IRmark>\n        <Sender>Employer</Sender>\n      </IRheader>\n")

        o.raw("      <FullPaymentSubmission>\n        <EmpRefs>\n")
        o.text("          <OfficeNo>", employer.taxOfficeNumber, "</OfficeNo>\n")
        o.text("          <PayeRef>", employer.taxOfficeReference, "</PayeRef>\n")
        o.text("          <AORef>", employer.accountsOfficeRef, "</AORef>\n")
        o.raw("        </EmpRefs>\n")
        o.text("        <RelatedTaxYear>", TaxYear2026.rtiCode, "</RelatedTaxYear>\n")

        o.raw("        <Employee>\n          <EmployeeDetails>\n")
        if !employee.nino.isEmpty {
            o.text("            <NINO>", employee.nino, "</NINO>\n")
        }
        o.raw("            <Name>\n")
        if !employee.title.isEmpty {
            o.text("              <Ttl>", employee.title, "</Ttl>\n")
        }
        o.text("              <Fore>", employee.forename, "</Fore>\n")
        o.text("              <Sur>", employee.surname, "</Sur>\n")
        o.raw("            </Name>\n")
        if !employee.dob.isEmpty {
            o.text("            <BirthDate>", employee.dob, "</BirthDate>\n")
        }
        if !employee.gender.isEmpty {
            o.text("            <Gender>", employee.gender, "</Gender>\n")
        }
        o.raw("          </EmployeeDetails>\n          <Employment>\n")
        o.text("            <PayId>", employee.payrollId, "</PayId>\n")

        o.raw("            <FiguresToDate>\n")
        o.money("              <TaxablePay>", ytdTaxableAfter, "</TaxablePay>\n")
        o.money("              <TotalTax>", ytdTaxAfter, "</TotalTax>\n")
        if result.studentLoanPence > 0 {
            o.money("              <StudentLoansTD>", result.studentLoanPence, "</StudentLoansTD>\n")
        }
        if result.postgradLoanPence > 0 {
            o.money("              <PostgradLoansTD>", result.postgradLoanPence, "</PostgradLoansTD>\n")
        }
        switch input.pensionScheme {
        case .netPay:
            o.money("              <EmpeePenContribnsPaidYTD>", result.pensionEeGrossPence, "</EmpeePenContribnsPaidYTD>\n")
        case .reliefAtSource:
            o.money("              <EmpeePenContribnsNotPaidYTD>", result.pensionEeCashPence, "</EmpeePenContribnsNotPaidYTD>\n")
        case .none:
            break
        }
        o.raw("            </FiguresToDate>\n            <Payment>\n")
        o.text("              <PayFreq>", input.frequency.rtiCode, "</PayFreq>\n")
        o.text("              <PmtDate>", employee.paymentDate, "</PmtDate>\n")
        switch input.frequency {
        case .monthly:
            o.raw("              <MonthNo>")
            o.appendInt(input.periodNumber)
            o.raw("</MonthNo>\n")
        case .weekly:
            o.raw("              <WeekNo>")
            o.appendInt(input.periodNumber)
            o.raw("</WeekNo>\n")
        }
        o.raw("              <PeriodsCovered>1</PeriodsCovered>\n")
        o.text("              <HoursWorked>", employee.hoursWorked, "</HoursWorked>\n")
        if input.w1m1 {
            o.text("              <TaxCode BasisNonCumulative=\"yes\">", input.taxCode, "</TaxCode>\n")
        } else {
            o.text("              <TaxCode>", input.taxCode, "</TaxCode>\n")
        }
        o.money("              <TaxablePay>", result.taxablePayPence, "</TaxablePay>\n")
        o.money("              <TaxDeductedOrRefunded>", result.payeTaxPence, "</TaxDeductedOrRefunded>\n")
        if result.studentLoanPence > 0 {
            o.raw("              <StudentLoanRecovered PlanType=\"")
            o.appendEscaped(input.studentLoan.rtiCode ?? "01", attribute: true)
            o.raw("\">")
            o.appendPence(result.studentLoanPence)
            o.raw("</StudentLoanRecovered>\n")
        }
        if result.postgradLoanPence > 0 {
            o.money("              <PostgradLoanRecovered>", result.postgradLoanPence, "</PostgradLoanRecovered>\n")
        }
        switch input.pensionScheme {
        case .netPay:
            o.money("              <EmpeePenContribnsPaid>", result.pensionEeGrossPence, "</EmpeePenContribnsPaid>\n")
        case .reliefAtSource:
            o.money("              <EmpeePenContribnsNotPaid>", result.pensionEeCashPence, "</EmpeePenContribnsNotPaid>\n")
        case .none:
            break
        }
        o.raw("            </Payment>\n            <NIlettersAndValues>\n")
        o.text("              <NIletter>", input.niCategory.letter, "</NIletter>\n")
        o.money("              <GrossEarningsForNICsInPd>", result.grossPayPence, "</GrossEarningsForNICsInPd>\n")
        o.money("              <GrossEarningsForNICsYTD>", ytdNiPayAfter, "</GrossEarningsForNICsYTD>\n")
        o.money("              <AtLELYTD>", result.niAtLelPence, "</AtLELYTD>\n")
        o.money("              <LELtoPTYTD>", result.niLelToPtPence, "</LELtoPTYTD>\n")
        o.money("              <PTtoUELYTD>", result.niPtToUelPence, "</PTtoUELYTD>\n")
        o.money("              <TotalEmpNICInPd>", totalNiInPd, "</TotalEmpNICInPd>\n")
        o.money("              <TotalEmpNICYTD>", totalNiYtd, "</TotalEmpNICYTD>\n")
        o.money("              <EmpeeContribnsInPd>", result.employeeNiPence, "</EmpeeContribnsInPd>\n")
        o.money("              <EmpeeContribnsYTD>", ytdEeNiAfter, "</EmpeeContribnsYTD>\n")
        o.raw("""
                    </NIlettersAndValues>
                  </Employment>
                </Employee>
              </FullPaymentSubmission>
            </IRenvelope>
          </Body>
        </GovTalkMessage>

        """)

        return o.makeString()
    }

    /// Validate that generated XML parses cleanly with Foundation's `XMLParser`.
    public static func validateWellFormed(_ xml: String) -> Bool {
        guard let data = xml.data(using: .utf8) else { return false }
        let parser = XMLParser(data: data)
        return parser.parse()
    }
}

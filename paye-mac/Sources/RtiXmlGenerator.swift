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

    public static func escapeText(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count + 8)
        for ch in raw {
            switch ch {
            case "&": out.append("&amp;")
            case "<": out.append("&lt;")
            case ">": out.append("&gt;")
            default: out.append(ch)
            }
        }
        return out
    }

    public static func escapeAttr(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count + 8)
        for ch in raw {
            switch ch {
            case "&": out.append("&amp;")
            case "<": out.append("&lt;")
            case ">": out.append("&gt;")
            case "\"": out.append("&quot;")
            case "'": out.append("&apos;")
            default: out.append(ch)
            }
        }
        return out
    }

    private static func textElem(_ indent: String, _ tag: String, _ value: String) -> String {
        "\(indent)<\(tag)>\(escapeText(value))</\(tag)>\n"
    }

    private static func attrTextElem(
        _ indent: String,
        _ tag: String,
        attrName: String,
        attrValue: String,
        _ value: String
    ) -> String {
        "\(indent)<\(tag) \(attrName)=\"\(escapeAttr(attrValue))\">\(escapeText(value))</\(tag)>\n"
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
        let periodStr = String(input.periodNumber)

        var out = ""
        out.reserveCapacity(4096)

        out += "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        out += "<!-- \(TaxYear2026.previewVendorNote): Preview only — awaiting HMRC 4-digit Vendor ID and ETS certification -->\n"
        out += "<GovTalkMessage xmlns=\"\(escapeAttr(TaxYear2026.govTalkNamespace))\">\n"

        out += "  <EnvelopeVersion>2.0</EnvelopeVersion>\n"
        out += "  <Header>\n"
        out += "    <MessageDetails>\n"
        out += textElem("      ", "Class", "HMRC-PAYE-RTI-FPS")
        out += textElem("      ", "Qualifier", "request")
        out += textElem("      ", "Function", "submit")
        out += textElem("      ", "CorrelationID", "")
        out += textElem("      ", "Transformation", "XML")
        out += textElem("      ", "GatewayTest", "1")
        out += "    </MessageDetails>\n"
        out += "    <SenderDetails>\n"
        out += "      <!-- Credentials intentionally omitted in preview mode -->\n"
        out += "    </SenderDetails>\n"
        out += "  </Header>\n"

        out += "  <GovTalkDetails>\n"
        out += "    <Keys>\n"
        out += attrTextElem("      ", "Key", attrName: "Type", attrValue: "TaxOfficeNumber", employer.taxOfficeNumber)
        out += attrTextElem("      ", "Key", attrName: "Type", attrValue: "TaxOfficeReference", employer.taxOfficeReference)
        out += "    </Keys>\n"
        out += "    <TargetDetails>\n"
        out += textElem("      ", "Organisation", "HMRC")
        out += "    </TargetDetails>\n"
        out += "    <ChannelRouting>\n"
        out += "      <Channel>\n"
        out += textElem("        ", "URI", TaxYear2026.previewVendorID)
        out += textElem("        ", "Product", TaxYear2026.previewProductName)
        out += textElem("        ", "Version", TaxYear2026.previewProductVersion)
        out += "      </Channel>\n"
        out += textElem("      ", "VendorID", TaxYear2026.previewVendorID)
        out += "    </ChannelRouting>\n"
        out += "  </GovTalkDetails>\n"

        out += "  <Body>\n"
        out += "    <IRenvelope xmlns=\"\(escapeAttr(TaxYear2026.fpsNamespace))\">\n"

        out += "      <IRheader>\n"
        out += "        <Keys>\n"
        out += attrTextElem("          ", "Key", attrName: "Type", attrValue: "TaxOfficeNumber", employer.taxOfficeNumber)
        out += attrTextElem("          ", "Key", attrName: "Type", attrValue: "TaxOfficeReference", employer.taxOfficeReference)
        out += "        </Keys>\n"
        out += textElem("        ", "PeriodEnd", employer.periodEndDate)
        out += textElem("        ", "DefaultCurrency", "GBP")
        out += "        <Manifest>\n"
        out += "          <Contains>\n"
        out += "            <Reference>\n"
        out += textElem("              ", "Namespace", TaxYear2026.fpsNamespace)
        out += textElem("              ", "SchemaVersion", TaxYear2026.fpsSchemaVersion)
        out += textElem("              ", "TopElementName", "FullPaymentSubmission")
        out += "            </Reference>\n"
        out += "          </Contains>\n"
        out += "        </Manifest>\n"
        out += attrTextElem("        ", "IRmark", attrName: "Type", attrValue: "generic", "PREVIEW-IRMARK-NOT-SUBMITTED")
        out += textElem("        ", "Sender", "Employer")
        out += "      </IRheader>\n"

        out += "      <FullPaymentSubmission>\n"
        out += "        <EmpRefs>\n"
        out += textElem("          ", "OfficeNo", employer.taxOfficeNumber)
        out += textElem("          ", "PayeRef", employer.taxOfficeReference)
        out += textElem("          ", "AORef", employer.accountsOfficeRef)
        out += "        </EmpRefs>\n"
        out += textElem("        ", "RelatedTaxYear", TaxYear2026.rtiCode)

        out += "        <Employee>\n"
        out += "          <EmployeeDetails>\n"
        if !employee.nino.isEmpty {
            out += textElem("            ", "NINO", employee.nino)
        }
        out += "            <Name>\n"
        if !employee.title.isEmpty {
            out += textElem("              ", "Ttl", employee.title)
        }
        out += textElem("              ", "Fore", employee.forename)
        out += textElem("              ", "Sur", employee.surname)
        out += "            </Name>\n"
        if !employee.dob.isEmpty {
            out += textElem("            ", "BirthDate", employee.dob)
        }
        if !employee.gender.isEmpty {
            out += textElem("            ", "Gender", employee.gender)
        }
        out += "          </EmployeeDetails>\n"

        out += "          <Employment>\n"
        out += textElem("            ", "PayId", employee.payrollId)

        out += "            <FiguresToDate>\n"
        out += textElem("              ", "TaxablePay", MoneyFormat.rtiDecimal(ytdTaxableAfter))
        out += textElem("              ", "TotalTax", MoneyFormat.rtiDecimal(ytdTaxAfter))
        if result.studentLoanPence > 0 {
            out += textElem("              ", "StudentLoansTD", MoneyFormat.rtiDecimal(result.studentLoanPence))
        }
        if result.postgradLoanPence > 0 {
            out += textElem("              ", "PostgradLoansTD", MoneyFormat.rtiDecimal(result.postgradLoanPence))
        }
        switch input.pensionScheme {
        case .netPay:
            out += textElem("              ", "EmpeePenContribnsPaidYTD", MoneyFormat.rtiDecimal(result.pensionEeGrossPence))
        case .reliefAtSource:
            out += textElem("              ", "EmpeePenContribnsNotPaidYTD", MoneyFormat.rtiDecimal(result.pensionEeCashPence))
        case .none:
            break
        }
        out += "            </FiguresToDate>\n"

        out += "            <Payment>\n"
        out += textElem("              ", "PayFreq", input.frequency.rtiCode)
        out += textElem("              ", "PmtDate", employee.paymentDate)
        switch input.frequency {
        case .monthly:
            out += textElem("              ", "MonthNo", periodStr)
        case .weekly:
            out += textElem("              ", "WeekNo", periodStr)
        }
        out += textElem("              ", "PeriodsCovered", "1")
        out += textElem("              ", "HoursWorked", employee.hoursWorked)
        if input.w1m1 {
            out += attrTextElem("              ", "TaxCode", attrName: "BasisNonCumulative", attrValue: "yes", input.taxCode)
        } else {
            out += textElem("              ", "TaxCode", input.taxCode)
        }
        out += textElem("              ", "TaxablePay", MoneyFormat.rtiDecimal(result.taxablePayPence))
        out += textElem("              ", "TaxDeductedOrRefunded", MoneyFormat.rtiDecimal(result.payeTaxPence))
        if result.studentLoanPence > 0 {
            let planCode = input.studentLoan.rtiCode ?? "01"
            out += attrTextElem(
                "              ",
                "StudentLoanRecovered",
                attrName: "PlanType",
                attrValue: planCode,
                MoneyFormat.rtiDecimal(result.studentLoanPence)
            )
        }
        if result.postgradLoanPence > 0 {
            out += textElem("              ", "PostgradLoanRecovered", MoneyFormat.rtiDecimal(result.postgradLoanPence))
        }
        switch input.pensionScheme {
        case .netPay:
            out += textElem("              ", "EmpeePenContribnsPaid", MoneyFormat.rtiDecimal(result.pensionEeGrossPence))
        case .reliefAtSource:
            out += textElem("              ", "EmpeePenContribnsNotPaid", MoneyFormat.rtiDecimal(result.pensionEeCashPence))
        case .none:
            break
        }
        out += "            </Payment>\n"

        out += "            <NIlettersAndValues>\n"
        out += textElem("              ", "NIletter", input.niCategory.letter)
        out += textElem("              ", "GrossEarningsForNICsInPd", MoneyFormat.rtiDecimal(result.grossPayPence))
        out += textElem("              ", "GrossEarningsForNICsYTD", MoneyFormat.rtiDecimal(ytdNiPayAfter))
        out += textElem("              ", "AtLELYTD", MoneyFormat.rtiDecimal(result.niAtLelPence))
        out += textElem("              ", "LELtoPTYTD", MoneyFormat.rtiDecimal(result.niLelToPtPence))
        out += textElem("              ", "PTtoUELYTD", MoneyFormat.rtiDecimal(result.niPtToUelPence))
        out += textElem("              ", "TotalEmpNICInPd", MoneyFormat.rtiDecimal(totalNiInPd))
        out += textElem("              ", "TotalEmpNICYTD", MoneyFormat.rtiDecimal(totalNiYtd))
        out += textElem("              ", "EmpeeContribnsInPd", MoneyFormat.rtiDecimal(result.employeeNiPence))
        out += textElem("              ", "EmpeeContribnsYTD", MoneyFormat.rtiDecimal(ytdEeNiAfter))
        out += "            </NIlettersAndValues>\n"

        out += "          </Employment>\n"
        out += "        </Employee>\n"
        out += "      </FullPaymentSubmission>\n"
        out += "    </IRenvelope>\n"
        out += "  </Body>\n"
        out += "</GovTalkMessage>\n"

        return out
    }

    /// Validate that generated XML parses cleanly with Foundation's `XMLParser`.
    public static func validateWellFormed(_ xml: String) -> Bool {
        guard let data = xml.data(using: .utf8) else { return false }
        let parser = XMLParser(data: data)
        return parser.parse()
    }
}

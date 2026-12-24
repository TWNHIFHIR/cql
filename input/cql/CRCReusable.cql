library CRCReusable version '1.0.0'

using FHIR version '4.0.1'

include FHIRHelpers version '4.0.1' called FHIRHelpers

include CRCCodeConcept version '1.0.0' called CodeConcept

context Patient

// 病人年齡計算（以滿幾歲計算，生日未到不加一歲）
// ReferenceDate 使用本次事前審查申請日期（Claim.created）轉成 Date 後傳入。
define function "PatientAgeInYearsAt"(ReferenceDate Date):
  if Patient.birthDate is null or ReferenceDate is null then null
  else years between
    FHIRHelpers.ToDate(Patient.birthDate)
    and ReferenceDate

define function "IsPatientAtLeastAgeAt"(ReferenceDate Date, MinimumAge Integer):
  "PatientAgeInYearsAt"(ReferenceDate) is not null
  and "PatientAgeInYearsAt"(ReferenceDate) >= MinimumAge

define function "IsPatientYoungerThanAgeAt"(ReferenceDate Date, MaximumAge Integer):
  "PatientAgeInYearsAt"(ReferenceDate) is not null
  and "PatientAgeInYearsAt"(ReferenceDate) < MaximumAge

define function "IsPatientAdultAt"(ReferenceDate Date):
  "IsPatientAtLeastAgeAt"(ReferenceDate, 18)


//大腸直腸癌疾病代碼：ICD-10-CM = C18、C19、C20、C21
define "主要疾病之ICD-10使用C18、C19、C20、C21":
  exists (
    [Claim] C
      where exists (
        C.diagnosis D
          where D.sequence = 1
            and exists ( 
              D.diagnosis.coding Cdg
                where (
                  Cdg in CodeConcept.ICD10CM2023
                  or Cdg in CodeConcept.ICD10CM2014
                )
                and Substring(Cdg.code, 0, 3) in CodeConcept.ICDCRC
            )
      )
  )

//註記判斷
define "續用註記為1":
  exists (
    [Claim] C
      where exists (
        C.item I
          where exists (
            I.modifier M
                where exists (
                  M.coding Cdg
                         where Cdg in CodeConcept.NHIContinuationStatus
                         and Cdg.code = '1'
                  )
          )
      )
  )


//註記判斷
define "續用註記為2":
  exists (
    [Claim] C
      where exists (
        C.item I
          where exists (
            I.modifier M
                where exists (
                  M.coding Cdg
                         where Cdg in CodeConcept.NHIContinuationStatus
                         and Cdg.code = '2'
                  )
          )
      )
  )

//申請類型判斷
define "申請類型":
  case
    when "續用註記為1" then '初次使用'
    when "續用註記為2" then '續用'
    else '無法判斷申請類型'
  end

define "初次申請":
  "申請類型" = '初次使用'

define "續用申請":
  "申請類型" = '續用'

define "申請類型未知":
  "申請類型" = '無法判斷申請類型'

// 醫令類別=1 (orderType = '1')
define "醫令類別為1":
 exists (
    [Claim] C
      where exists (
        C.item I
          where exists (
            I.productOrService.coding PSC
              where PSC in CodeConcept.NHIOrderType
              and PSC.code in CodeConcept."醫令類別"
          )
      )
  )


// 是否有本次藥物申請紀錄
// 用於各 Library 的「申請資料存在」
define function "HasMedicationPlanRecord"(PlanRecordMedicationCodes List<String>):
  exists (
    [MedicationRequest] MR
    where MR.intent = 'plan'
      and "HasMedicationCode"(MR, PlanRecordMedicationCodes)
  )

// 指定藥物本次申請療程起迄日期
// 用於各 Library 的「療程期間資料存在」，需搭配療程上限規則與缺資料報告。
define function "HasMedicationPlanTiming"(PlanTimingMedicationCodes List<String>):
  exists (
    [MedicationRequest] MR
    where "IsMedicationPlan"(MR, PlanTimingMedicationCodes)
  )

// 是否有歷史藥物醫令紀錄
define function "HasMedicationOrderRecord"(OrderRecordMedicationCodes List<String>):
  exists (
    [MedicationRequest] MR
    where MR.intent = 'order'
      and "HasMedicationCode"(MR, OrderRecordMedicationCodes)
  )

// 是否有任一藥物紀錄
define function "HasMedicationRecord"(MedicationRecordCodes List<String>):
  exists (
    [MedicationRequest] MR
    where "HasMedicationCode"(MR, MedicationRecordCodes)
  )

// 是否有指定類別的 Observation
define function "HasObservationCategory"(CategoryCode String):
  exists (
    [Observation] O
    where exists (
      O.category C
        where exists (
          C.coding Cdg
            where Cdg in CodeConcept.NHIPASSupportingInfoType
              and Cdg.code = CategoryCode
        )
    )
  )

// 是否有指定 LOINC 代碼的 Observation
define function "HasObservationCode"(Codes List<String>):
  exists (
    [Observation] O
    where exists (
      O.code.coding Cdg
      where Cdg in CodeConcept.LOINC
        and Cdg.code in Codes
    )
  )

//============================================
// 共用邏輯：資料存在判斷
// 適用於多個 Library 的必要資料檢查；只判斷資料是否存在，不判斷內容是否符合規則。
//============================================

//============================================
// 共用邏輯：指定期間內的報告檢核
// 適用於各 Library 的「三個月內有影像檢查報告」與「三個月內有檢查報告」
// 由各 Library 傳入自己的代碼清單與回推天數
//============================================

//報告日期是否落在參考日期前指定天數內
define function "IsReportWithinDaysBefore"(Report DiagnosticReport, ReferenceDate DateTime, LookbackDays Integer):
  Report.effective is not null
  and ReferenceDate is not null
  and FHIRHelpers.ToDateTime(Report.effective) <= ReferenceDate
  and (days between FHIRHelpers.ToDateTime(Report.effective) and ReferenceDate) <= LookbackDays

// 是否有指定影像報告代碼，且檢查日在參考日期前指定天數內。
define function "HasRecentImageReport"(ReportCodes List<String>, ReferenceDate DateTime, LookbackDays Integer):
  exists (
    [DiagnosticReport] O
    where exists (
      O.code.coding Cdg
      where (
        Cdg in CodeConcept.ICD10PCS2023Image
        or Cdg in CodeConcept.ICD10PCS2014Image
      )
      and Cdg.code in ReportCodes
    )
    and "IsReportWithinDaysBefore"(O, ReferenceDate, LookbackDays)
  )

// 是否有指定檢查報告代碼，且檢查日在參考日期前指定天數內。
define function "HasRecentDiagnosticReport"(ReportCodes List<String>, ReferenceDate DateTime, LookbackDays Integer):
  exists (
    [DiagnosticReport] O
    where exists (
      O.code.coding Cdg
      where Cdg in CodeConcept.LOINC
      and Cdg.code in ReportCodes
    )
    and "IsReportWithinDaysBefore"(O, ReferenceDate, LookbackDays)
  )

// 病理報告檢體種類含 colon（不區分大小寫，支援跨行）。
define "ColonSpecimenPattern": '(?is).*colon.*'

// CRC 三個月內有檢查報告，符合任一即可：
//   (1) LOINC 65755-1
//   (2) LOINC 66121-5 且檢體種類（DiagnosticReport.code.text）含 colon
define function "HasRecentCRCDiagnosticReport"(ReferenceDate DateTime, LookbackDays Integer):
  exists (
    [DiagnosticReport] O
    where "IsReportWithinDaysBefore"(O, ReferenceDate, LookbackDays)
      and (
        exists (
          O.code.coding Cdg
          where Cdg in CodeConcept.LOINC
            and Cdg.code in CodeConcept.DiagnosticReportCode
        )
        or (
          exists (
            O.code.coding Cdg
            where Cdg in CodeConcept.LOINC
              and Cdg.code in CodeConcept.PathologyReportCode
          )
          and O.code.text is not null
          and Matches(O.code.text.value, "ColonSpecimenPattern")
        )
      )
  )

//============================================
// 共用邏輯：癌症分期 M 值檢核
// 適用於各 Library 的 M>=1 規則
// 目前採 strict 格式，只接受 M 後面緊接數字，例如 M1、T3N1M1
//============================================

// 是否有符合指定 regex 的癌症分期 M 值。
define function "HasCancerStageMValue"(MValuePattern String):
  Count(
    [Observation] O
    where exists (
      O.code.coding Cdg
      where Cdg.code = '399390009'
        and Cdg in CodeConcept.SNOMED
    )
    and O.value is not null
    and O.value is FHIR.string
    and Matches((O.value as FHIR.string).value, MValuePattern)
  ) > 0

define "癌症分期分數或結果為M>=1":
  "HasCancerStageMValue"('(?s).*M[1-9].*')

//============================================
// 共用邏輯：用藥線別檢核
// 適用於多個 Library 的第一線、第二線、二線以上等線別規則
//============================================

// 是否有指定單一用藥線別。
define function "HasLineOfTherapy"(LineCode String):
  exists (
    [Claim] C
      where exists (
        C.item I
          where exists (
            I.modifier M
              where exists (
                M.coding Cdg
                  where Cdg in CodeConcept.NHILOT
                    and Cdg.code = LineCode
              )
          )
      )
  )

// 是否有指定任一用藥線別。
define function "HasLineOfTherapyIn"(LineCodes List<String>):
  exists (
    [Claim] C
      where exists (
        C.item I
          where exists (
            I.modifier M
              where exists (
                M.coding Cdg
                  where Cdg in CodeConcept.NHILOT
                    and Cdg.code in LineCodes
              )
          )
      )
  )

//============================================
// 共用邏輯：基因檢測與特定治療資料存在
// 適用於多個 Library 的必要資料檢查
//============================================

define function "HasValidTiming"(MedicationRequestForTiming MedicationRequest):
  MedicationRequestForTiming.dosageInstruction is not null
  and Count(MedicationRequestForTiming.dosageInstruction) > 0
  and MedicationRequestForTiming.dosageInstruction[0].timing is not null
  and MedicationRequestForTiming.dosageInstruction[0].timing.repeat is not null
  and MedicationRequestForTiming.dosageInstruction[0].timing.repeat.bounds is Period
  and (MedicationRequestForTiming.dosageInstruction[0].timing.repeat.bounds as Period).start is not null
  and (MedicationRequestForTiming.dosageInstruction[0].timing.repeat.bounds as Period).end is not null

// 取得 MedicationRequest 的起始時間
define function "GetStartTime"(MedicationRequestForStart MedicationRequest):
  start of (MedicationRequestForStart.dosageInstruction[0].timing.repeat.bounds as Period)

// 本次事前審查申請日期：最新一筆 Claim 的 created
define "本次事前審查申請日期":
  FHIRHelpers.ToDateTime(
    Last(
      [Claim] C
        where C.created is not null
        sort by FHIRHelpers.ToDateTime(created)
    ).created
  )

// 取得 MedicationRequest 的結束時間  
define function "GetEndTime"(MedicationRequestForEnd MedicationRequest):
  end of (MedicationRequestForEnd.dosageInstruction[0].timing.repeat.bounds as Period)

// 檢查 MedicationRequest 是否為指定藥物申請
define function "HasMedicationCode"(MedicationRequestToCheck MedicationRequest, MedicationCodesToCheck List<String>):
  exists (
    MedicationRequestToCheck.medication.coding Cdg
    where Cdg in CodeConcept.NHIMedication
      and Cdg.code in MedicationCodesToCheck
  )

// 是否出現指定藥物用藥紀錄，不檢查療程時間
define function "HasMedicationUse"(MedicationUseCodes List<String>):
  exists (
    [MedicationRequest] MR
    where "HasMedicationCode"(MR, MedicationUseCodes)
  )

// 本次藥物申請（plan）
define function "IsMedicationPlan"(PlanMedicationRequest MedicationRequest, PlanMedicationCodes List<String>):
  PlanMedicationRequest.intent = 'plan'
  and "HasMedicationCode"(PlanMedicationRequest, PlanMedicationCodes)
  and "HasValidTiming"(PlanMedicationRequest)

// 歷史藥物醫令（order）
define function "IsMedicationOrder"(OrderMedicationRequest MedicationRequest, OrderMedicationCodes List<String>):
  OrderMedicationRequest.intent = 'order'
  and "HasMedicationCode"(OrderMedicationRequest, OrderMedicationCodes)
  and "HasValidTiming"(OrderMedicationRequest)

// 歷史藥物療程結束時間早於或等於本次申請療程開始時間
define function "IsBeforeMedicationPlan"(PriorMR MedicationRequest, CurrentMR MedicationRequest):
  "GetEndTime"(PriorMR) <= "GetStartTime"(CurrentMR)

// 兩筆藥物療程期間有重疊
define function "MedicationPeriodsOverlap"(LeftMR MedicationRequest, RightMR MedicationRequest):
  "GetStartTime"(LeftMR) <= "GetEndTime"(RightMR)
  and "GetEndTime"(LeftMR) >= "GetStartTime"(RightMR)

// 任兩種指定藥物用藥紀錄期間是否重疊
define function "HasMedicationPeriodsOverlap"(DrugCodesA List<String>, DrugCodesB List<String>):
  exists (
    [MedicationRequest] MRA
    where "HasMedicationCode"(MRA, DrugCodesA)
      and "HasValidTiming"(MRA)
      and exists (
        [MedicationRequest] MRB
        where MRB.id != MRA.id
          and "HasMedicationCode"(MRB, DrugCodesB)
          and "HasValidTiming"(MRB)
          and "MedicationPeriodsOverlap"(MRA, MRB)
      )
  )

// 是否於本次指定藥物申請前，曾使用過指定歷史藥物
define function "HasPriorMedicationUse"(CurrentDrugCodes List<String>, PriorDrugCodes List<String>):
  exists (
    [MedicationRequest] CurrentMR
    where "IsMedicationPlan"(CurrentMR, CurrentDrugCodes)
      and exists (
        [MedicationRequest] PriorMR
        where "IsMedicationOrder"(PriorMR, PriorDrugCodes)
          and "IsBeforeMedicationPlan"(PriorMR, CurrentMR)
      )
  )

// 是否於本次指定藥物申請前，曾併用兩種指定歷史藥物
define function "HasPriorConcurrentMedicationUse"(CurrentDrugCodes List<String>, PriorDrugCodesA List<String>, PriorDrugCodesB List<String>):
  exists (
    [MedicationRequest] CurrentMR
    where "IsMedicationPlan"(CurrentMR, CurrentDrugCodes)
      and exists (
        [MedicationRequest] PriorA
        where "IsMedicationOrder"(PriorA, PriorDrugCodesA)
          and "IsBeforeMedicationPlan"(PriorA, CurrentMR)
          and exists (
            [MedicationRequest] PriorB
            where "IsMedicationOrder"(PriorB, PriorDrugCodesB)
              and "MedicationPeriodsOverlap"(PriorA, PriorB)
              and "IsBeforeMedicationPlan"(PriorB, CurrentMR)
          )
      )
  )

// 本次指定藥物申請期間，是否與另一指定藥物申請期間重疊
define function "HasConcurrentMedicationPlan"(CurrentDrugCodes List<String>, ConcurrentDrugCodes List<String>):
  exists (
    [MedicationRequest] CurrentMR
    where "IsMedicationPlan"(CurrentMR, CurrentDrugCodes)
      and exists (
        [MedicationRequest] ConcurrentMR
        where ConcurrentMR.id != CurrentMR.id
          and "IsMedicationPlan"(ConcurrentMR, ConcurrentDrugCodes)
          and "MedicationPeriodsOverlap"(CurrentMR, ConcurrentMR)
      )
  )

// 本次指定藥物申請期間，是否與指定藥物用藥紀錄期間重疊
define function "HasConcurrentMedicationUse"(CurrentDrugCodes List<String>, ConcurrentDrugCodes List<String>):
  exists (
    [MedicationRequest] CurrentMR
    where "IsMedicationPlan"(CurrentMR, CurrentDrugCodes)
      and exists (
        [MedicationRequest] ConcurrentMR
        where ConcurrentMR.id != CurrentMR.id
          and "HasMedicationCode"(ConcurrentMR, ConcurrentDrugCodes)
          and "HasValidTiming"(ConcurrentMR)
          and "MedicationPeriodsOverlap"(CurrentMR, ConcurrentMR)
      )
  )

// 本次指定藥物申請期間，是否與指定藥物醫令期間重疊
define function "HasConcurrentMedicationOrder"(CurrentDrugCodes List<String>, ConcurrentDrugCodes List<String>):
  exists (
    [MedicationRequest] CurrentMR
    where "IsMedicationPlan"(CurrentMR, CurrentDrugCodes)
      and exists (
        [MedicationRequest] ConcurrentMR
        where "IsMedicationOrder"(ConcurrentMR, ConcurrentDrugCodes)
          and "MedicationPeriodsOverlap"(CurrentMR, ConcurrentMR)
      )
  )

// 本次指定藥物申請期間，是否同時與兩種指定藥物醫令期間重疊
define function "HasConcurrentMedicationOrders2"(CurrentDrugCodes List<String>, ConcurrentDrugCodesA List<String>, ConcurrentDrugCodesB List<String>):
  exists (
    [MedicationRequest] CurrentMR
    where "IsMedicationPlan"(CurrentMR, CurrentDrugCodes)
      and exists (
        [MedicationRequest] ConcurrentA
        where "IsMedicationOrder"(ConcurrentA, ConcurrentDrugCodesA)
          and "MedicationPeriodsOverlap"(CurrentMR, ConcurrentA)
      )
      and exists (
        [MedicationRequest] ConcurrentB
        where "IsMedicationOrder"(ConcurrentB, ConcurrentDrugCodesB)
          and "MedicationPeriodsOverlap"(CurrentMR, ConcurrentB)
      )
  )

// 本次指定藥物申請期間，是否同時與三種指定藥物醫令期間重疊
define function "HasConcurrentMedicationOrders3"(CurrentDrugCodes List<String>, ConcurrentDrugCodesA List<String>, ConcurrentDrugCodesB List<String>, ConcurrentDrugCodesC List<String>):
  exists (
    [MedicationRequest] CurrentMR
    where "IsMedicationPlan"(CurrentMR, CurrentDrugCodes)
      and exists (
        [MedicationRequest] ConcurrentA
        where "IsMedicationOrder"(ConcurrentA, ConcurrentDrugCodesA)
          and "MedicationPeriodsOverlap"(CurrentMR, ConcurrentA)
      )
      and exists (
        [MedicationRequest] ConcurrentB
        where "IsMedicationOrder"(ConcurrentB, ConcurrentDrugCodesB)
          and "MedicationPeriodsOverlap"(CurrentMR, ConcurrentB)
      )
      and exists (
        [MedicationRequest] ConcurrentC
        where "IsMedicationOrder"(ConcurrentC, ConcurrentDrugCodesC)
          and "MedicationPeriodsOverlap"(CurrentMR, ConcurrentC)
      )
  )

// 指定藥物本次申請療程天數是否未超過上限
define function "HasMedicationPlanDurationWithin"(CurrentDrugCodes List<String>, MaxDays Integer):
  exists (
    [MedicationRequest] CurrentMR
    where "IsMedicationPlan"(CurrentMR, CurrentDrugCodes)
      and days between "GetStartTime"(CurrentMR)
          and "GetEndTime"(CurrentMR) <= MaxDays
  )

// 指定藥物所有申請療程天數加總是否未超過上限
define function "HasMedicationTotalDurationWithin"(DrugCodes List<String>, MaxDays Integer):
  Coalesce(
    Sum(
      [MedicationRequest] MR
      where MR.intent = 'plan'
        and (MR.status is null or MR.status in { 'active', 'completed', 'on-hold' })
        and "HasMedicationCode"(MR, DrugCodes)
        and "HasValidTiming"(MR)
      return
        days between "GetStartTime"(MR)
          and "GetEndTime"(MR)
    ),
    0
  ) <= MaxDays

// 取得檢驗數值，相容 valueInteger、valueDecimal、valueQuantity、valueString（可解析為數字）四種型態；皆不符合則回傳 null
define function "GetNumericValue"(V Choice<FHIR.integer, FHIR.decimal, Quantity, FHIR.string>):
  case
    when V is FHIR.integer then (V as FHIR.integer).value
    when V is FHIR.decimal then (V as FHIR.decimal).value
    when V is Quantity then (V as Quantity).value
    when V is FHIR.string then ToDecimal((V as FHIR.string).value)
    else null
  end

// 是否有同藥物先前療程與本次療程間隔超過指定天數
define function "HasPriorMedicationGapLongerThan"(CurrentDrugCodes List<String>, GapDays Integer):
  exists (
    [MedicationRequest] CurrentMR
    where "IsMedicationPlan"(CurrentMR, CurrentDrugCodes)
      and exists (
        [MedicationRequest] PreviousMR
        where PreviousMR.id != CurrentMR.id
          and "IsMedicationPlan"(PreviousMR, CurrentDrugCodes)
          and "GetEndTime"(PreviousMR) < "GetStartTime"(CurrentMR)
          and days between "GetEndTime"(PreviousMR)
              and "GetStartTime"(CurrentMR) > GapDays
      )
  )

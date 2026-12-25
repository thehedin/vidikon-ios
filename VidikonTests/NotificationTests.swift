import XCTest
@testable import Vidikon

final class NotificationTests: XCTestCase {
    private let globalKeys = NotificationKeys.legacyGlobalKeys

    func testLegacyProfileKeepsItsOwnState() {
        let snapshot: [String: NotificationValue] = [
            "payment_baseline_ready@legacy": .bool(true),
            "seen_payments@legacy": .stringSet(["id:1", "id:2"]),
            "last_balance_check_at@legacy": .long(1_000),
            "balance_notified_cycle@legacy": .string("2026-12"),
        ]
        XCTAssertNil(legacyMigrationPlan(snapshot: snapshot, profileId: "legacy", legacyGlobalKeys: globalKeys))
    }

    func testLegacyProfileAbsorbsGlobalKeysWithoutDroppingItsOwn() {
        let snapshot: [String: NotificationValue] = [
            "payment_baseline_ready@legacy": .bool(true),
            "seen_payments@legacy": .stringSet(["id:2"]),
            "payment_baseline_ready": .bool(false),
            "seen_payments": .stringSet(["id:1"]),
            "last_payment_check_at": .long(500),
        ]
        let plan = legacyMigrationPlan(snapshot: snapshot, profileId: "legacy", legacyGlobalKeys: globalKeys)
        XCTAssertEqual(plan?.writes, ["last_payment_check_at@legacy": .long(500)])
        XCTAssertEqual(
            plan?.removals,
            ["payment_baseline_ready", "seen_payments", "last_payment_check_at"]
        )
        XCTAssertTrue(plan?.removals.allSatisfy { !$0.hasSuffix("@legacy") } == true)
    }

    func testRealProfileTakesOverBothLegacyLayers() {
        let snapshot: [String: NotificationValue] = [
            "payment_baseline_ready@legacy": .bool(true),
            "seen_payments@legacy": .stringSet(["id:1"]),
            "last_balance_check_at": .long(900),
        ]
        let plan = legacyMigrationPlan(snapshot: snapshot, profileId: "profile-1", legacyGlobalKeys: globalKeys)
        XCTAssertEqual(
            plan?.writes,
            [
                "payment_baseline_ready@profile-1": .bool(true),
                "seen_payments@profile-1": .stringSet(["id:1"]),
                "last_balance_check_at@profile-1": .long(900),
            ]
        )
        XCTAssertEqual(
            plan?.removals,
            ["payment_baseline_ready@legacy", "seen_payments@legacy", "last_balance_check_at"]
        )
    }

    func testRealProfilePrefersWorkerStateOverGlobal() {
        let snapshot: [String: NotificationValue] = [
            "seen_payments@legacy": .stringSet(["id:2"]),
            "seen_payments": .stringSet(["id:1"]),
        ]
        let plan = legacyMigrationPlan(snapshot: snapshot, profileId: "profile-1", legacyGlobalKeys: globalKeys)
        XCTAssertEqual(plan?.writes, ["seen_payments@profile-1": .stringSet(["id:2"])])
        XCTAssertEqual(plan?.removals, ["seen_payments@legacy", "seen_payments"])
    }

    func testRealProfileKeepsNewerStateAndOnlyRemovesOldSources() {
        let snapshot: [String: NotificationValue] = [
            "seen_payments@profile-1": .stringSet(["id:9"]),
            "seen_payments@legacy": .stringSet(["id:2"]),
            "seen_payments": .stringSet(["id:1"]),
        ]
        let plan = legacyMigrationPlan(snapshot: snapshot, profileId: "profile-1", legacyGlobalKeys: globalKeys)
        XCTAssertEqual(plan?.writes.isEmpty, true)
        XCTAssertEqual(plan?.removals, ["seen_payments@legacy", "seen_payments"])
    }

    func testReturnsNullWhenThereIsNothingToMigrate() {
        let snapshot: [String: NotificationValue] = [
            "seen_payments@profile-1": .stringSet(["id:9"]),
            "last_post_id": .int(10),
        ]
        XCTAssertNil(legacyMigrationPlan(snapshot: snapshot, profileId: "profile-1", legacyGlobalKeys: globalKeys))
        XCTAssertNil(legacyMigrationPlan(snapshot: [:], profileId: "profile-1", legacyGlobalKeys: globalKeys))
    }

    func testMigrationNeverTouchesKeysOfOtherProfiles() {
        let snapshot: [String: NotificationValue] = [
            "seen_payments@other": .stringSet(["id:5"]),
            "seen_payments": .stringSet(["id:1"]),
        ]
        let plan = legacyMigrationPlan(snapshot: snapshot, profileId: "profile-1", legacyGlobalKeys: globalKeys)
        XCTAssertNil(plan?.writes["seen_payments@other"])
        XCTAssertFalse(plan?.removals.contains("seen_payments@other") == true)
    }

    func testFreshPostsIgnorePinnedOrder() {
        let posts = [
            VkPost(id: 100, date: "01.01.2020", text: "Закреплённый пост"),
            VkPost(id: 105, date: "01.02.2026", text: "Свежий пост"),
            VkPost(id: 103, date: "01.01.2026", text: "Предыдущий пост"),
        ]
        XCTAssertEqual(freshVkPosts(posts, lastId: 101).map(\.id), [105, 103])
        XCTAssertTrue(freshVkPosts([
            VkPost(id: 100, date: "01.01.2026", text: "Старый пост"),
            VkPost(id: 99, date: "31.12.2025", text: "Ещё старее"),
        ], lastId: 100).isEmpty)
    }

    func testNewsDigestMentionsEveryPost() {
        let posts = [
            VkPost(id: 105, date: "01.02.2026", text: "Первая строка свежего поста\nпродолжение"),
            VkPost(id: 103, date: "01.01.2026", text: "Заголовок предыдущего поста"),
        ]
        XCTAssertEqual(
            newsDigestText(posts),
            "2 новые записи в сообществе «Видикон»\n• Первая строка свежего поста\n• Заголовок предыдущего поста"
        )
        let five = (1...5).map { VkPost(id: 100 + $0, date: "01.02.2026", text: "Пост \($0)") }
        XCTAssertTrue(newsDigestText(five).hasPrefix("5 новых записей в сообществе"))
        XCTAssertEqual(
            newsDigestText([VkPost(id: 105, date: "01.02.2026", text: "Обычная новость\nс подробностями")]),
            "Обычная новость\nс подробностями"
        )
    }

    func testPaymentDedupUsesBaselineThenSkipsSeenIds() {
        let first = Payment(amount: "100", paymentId: "1")
        let second = Payment(amount: "50", paymentId: "2")
        let established = observePayments([first], PaymentObservation())
        XCTAssertNil(established.text)
        XCTAssertTrue(established.observation.baselineReady)
        XCTAssertEqual(established.observation.seen, ["id:1"])
        let same = observePayments([first], established.observation)
        XCTAssertNil(same.text)
        let fresh = observePayments([second, first], established.observation)
        XCTAssertEqual(fresh.text, "Новый платёж на сумму 50 рублей")
        XCTAssertTrue(fresh.observation.seen.contains("id:1"))
        XCTAssertTrue(fresh.observation.seen.contains("id:2"))
        let again = observePayments([second, first], fresh.observation)
        XCTAssertNil(again.text)
    }

    func testPendingPaymentMatchesOnlyCreditedRows() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let started = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10))!
        let startedAt = Int64(started.timeIntervalSince1970 * 1000)

        // Отклонённая запись не закрывает заявку.
        XCTAssertNil(matchPendingPayment(
            payments: [Payment(date: "15 декабря 2026", amount: "100", status: "Отклонён", paymentId: "8")],
            seenKeys: [],
            startedAt: startedAt
        ))
        // Нечитаемая дата не доказывает зачисление после отправки на шлюз.
        XCTAssertNil(matchPendingPayment(
            payments: [Payment(date: "неизвестно", amount: "100", paymentId: "9")],
            seenKeys: [],
            startedAt: startedAt
        ))
        // В один день предпочитаем запись с суммой заявки.
        let sameDay = [
            Payment(date: "15 декабря 2026", amount: "100,00", paymentId: "21"),
            Payment(date: "15 декабря 2026", amount: "250,00", paymentId: "22"),
        ]
        XCTAssertEqual(
            matchPendingPayment(payments: sameDay, seenKeys: [], startedAt: startedAt, expectedSum: "250,00")?.paymentId,
            "22"
        )
        // Отрицание известных статусов зачисления не должно закрывать заявку.
        XCTAssertFalse(paymentIsCredited("Не принят"))
        XCTAssertFalse(paymentIsCredited("Не выполнен"))
        XCTAssertFalse(paymentIsCredited("Не проведён"))
        XCTAssertFalse(paymentIsCredited("Не проведен"))
        XCTAssertTrue(paymentIsCredited("Принят"))
        XCTAssertNil(matchPendingPayment(
            payments: [Payment(date: "15 декабря 2026", amount: "100", status: "Не принят", paymentId: "10")],
            seenKeys: [],
            startedAt: startedAt
        ))
        XCTAssertNil(matchPendingPayment(
            payments: [Payment(date: "15 декабря 2026", amount: "100", status: "Не выполнен", paymentId: "11")],
            seenKeys: [],
            startedAt: startedAt
        ))
        XCTAssertNil(matchPendingPayment(
            payments: [Payment(date: "15 декабря 2026", amount: "100", status: "Не проведён", paymentId: "12")],
            seenKeys: [],
            startedAt: startedAt
        ))
    }

    func testSyncIntervals() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12))!
        let millis = Int64(now.timeIntervalSince1970 * 1000)
        let due = syncDecision(
            now: now,
            preferences: NotificationPreferences(),
            notificationsEnabled: true,
            hasSubscriber: true,
            lastNewsCheckAt: 0,
            lastPaymentCheckAt: 0,
            lastBalanceCheckAt: 0,
            balanceNotifiedCycle: nil,
            calendar: calendar
        )
        XCTAssertTrue(due.checkNews)
        XCTAssertFalse(due.checkPayments)
        XCTAssertTrue(due.checkBalance)
        let recent = syncDecision(
            now: now,
            preferences: NotificationPreferences(payments: true),
            notificationsEnabled: true,
            hasSubscriber: true,
            lastNewsCheckAt: millis,
            lastPaymentCheckAt: millis,
            lastBalanceCheckAt: millis,
            balanceNotifiedCycle: nil,
            calendar: calendar
        )
        XCTAssertFalse(recent.checkNews)
        XCTAssertFalse(recent.checkPayments)
        XCTAssertFalse(recent.checkBalance)
        let early = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10))!
        let beforeWindow = syncDecision(
            now: early,
            preferences: NotificationPreferences(balance: true, payments: true),
            notificationsEnabled: true,
            hasSubscriber: true,
            lastNewsCheckAt: 0,
            lastPaymentCheckAt: 0,
            lastBalanceCheckAt: 0,
            balanceNotifiedCycle: nil,
            calendar: calendar
        )
        XCTAssertFalse(beforeWindow.checkBalance)
        XCTAssertTrue(beforeWindow.checkPayments)
    }

    func testBalanceCheckRules() {
        let short = balanceDecision(
            balance: 100,
            rents: [600],
            payments: [],
            day: 21,
            month: 12,
            year: 2026,
            cycle: nil,
            notified: []
        )
        XCTAssertEqual(short.shortfall!, 500, accuracy: 0.001)
        XCTAssertEqual(short.cycle, "2026-12")
        let enough = balanceDecision(
            balance: 600,
            rents: [600],
            payments: [],
            day: 21,
            month: 12,
            year: 2026,
            cycle: nil,
            notified: []
        )
        XCTAssertNil(enough.shortfall)
        XCTAssertEqual(enough.cycle, "2026-12")
        // Платёж 1-го числа сам по себе не списание: при низком балансе
        // предупреждение всё равно нужно.
        let paymentOnFirst = balanceDecision(
            balance: 10,
            rents: [600],
            payments: [Payment(date: "1 декабря 2026", amount: "600")],
            day: 21,
            month: 12,
            year: 2026,
            cycle: nil,
            notified: []
        )
        XCTAssertEqual(paymentOnFirst.shortfall!, 590, accuracy: 0.001)
        let tooEarly = balanceDecision(
            balance: 10,
            rents: [600],
            payments: [],
            day: 19,
            month: 12,
            year: 2026,
            cycle: nil,
            notified: []
        )
        XCTAssertNil(tooEarly.shortfall)
        XCTAssertNil(tooEarly.cycle)
    }

    func testPaymentRowIsNeverTheMonthlyCharge() {
        var moscow = moscowCabinetCalendar()
        moscow.timeZone = moscowTimeZone()
        let beforeFirst = moscow.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23))!
        let firstMorning = moscow.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 0, minute: 30))!
        let later = moscow.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12))!
        // До 1 декабря списания декабря ещё не было.
        XCTAssertFalse(wasChargedThisMonth(month: 12, year: 2026, now: beforeFirst, calendar: moscow))
        // Списание — календарный факт 1-го числа по Москве, не платёж.
        XCTAssertTrue(wasChargedThisMonth(month: 12, year: 2026, now: firstMorning, calendar: moscow))
        XCTAssertTrue(wasChargedThisMonth(month: 12, year: 2026, now: later, calendar: moscow))

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        // 30 ноября 22:30 UTC — в Москве уже 1 декабря.
        let utcEvening = utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 22, minute: 30))!
        XCTAssertTrue(wasChargedThisMonth(month: 12, year: 2026, now: utcEvening, calendar: moscow))
    }

    func testStartupRetriesOnlyTransientLoginFailures() {
        XCTAssertTrue(LoginFailurePolicy.isDefinitive("Неверный логин или пароль"))
        XCTAssertTrue(LoginFailurePolicy.isDefinitive("Кабинет запросил капчу — откройте сайт в браузере"))
        XCTAssertFalse(LoginFailurePolicy.isDefinitive("Не удалось получить CSRF-токен кабинета"))
        XCTAssertFalse(LoginFailurePolicy.isDefinitive("timeout"))
    }

    func testNotificationTapStartsSilentLoginWithoutSession() {
        XCTAssertTrue(NotificationLoginPolicy.shouldStart(
            token: nil,
            alreadyAttempted: false,
            pendingToken: nil,
            loading: false,
            profileBusy: false,
            profilesLoaded: true,
            hasActiveProfile: true
        ))
    }

    func testNotificationTapDoesNotRetryFailedSilentLogin() {
        XCTAssertFalse(NotificationLoginPolicy.shouldStart(
            token: nil,
            alreadyAttempted: true,
            pendingToken: nil,
            loading: false,
            profileBusy: false,
            profilesLoaded: true,
            hasActiveProfile: true
        ))
    }

    func testNotificationTapWaitsForSessionAndOperations() {
        XCTAssertFalse(NotificationLoginPolicy.shouldStart(
            token: "token",
            alreadyAttempted: false,
            pendingToken: nil,
            loading: false,
            profileBusy: false,
            profilesLoaded: true,
            hasActiveProfile: true
        ))
        XCTAssertFalse(NotificationLoginPolicy.shouldStart(
            token: nil,
            alreadyAttempted: false,
            pendingToken: "pending",
            loading: false,
            profileBusy: false,
            profilesLoaded: true,
            hasActiveProfile: true
        ))
        XCTAssertFalse(NotificationLoginPolicy.shouldStart(
            token: nil,
            alreadyAttempted: false,
            pendingToken: nil,
            loading: true,
            profileBusy: false,
            profilesLoaded: true,
            hasActiveProfile: true
        ))
        XCTAssertFalse(NotificationLoginPolicy.shouldStart(
            token: nil,
            alreadyAttempted: false,
            pendingToken: nil,
            loading: false,
            profileBusy: false,
            profilesLoaded: false,
            hasActiveProfile: true
        ))
    }
}

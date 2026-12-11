import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
}

private func expectFailure(_ operation: () throws -> Void) {
    do {
        try operation()
        preconditionFailure("Invalid change was accepted")
    } catch {}
}

private final class MockChatProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> Data)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let data = try Self.handler!(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}

@main
private struct SettingsChatTests {
    static func main() async throws {
        let suite = "sumibi-settings-chat-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SharedSettingsStore(defaults: defaults)
        testPCCRomajiReading()
        testAppleAIAvailabilityCopy()
        testPCCSettings(store, defaults)
        try await testPCCQuotaRouting()
        testGameSettings(store, defaults)
        try testProposals(store)
        try testLegacyUsage(store, defaults)
        try testProviders(store, defaults)
        try testUsageContext(store)
        try await testTransport(store)
        try await testGeminiAgeGate(store)
        try await testGoogleTransport(store)
        try await testConsultationTransport(store)
        print("Chat checks passed: PCC defaults/consent, settings safety, legacy usage, usage context, consultation requests, conversion compatibility (mock API; not a live LLM evaluation)")
    }

    static func testPCCQuotaRouting() async throws {
        enum MockFailure: Error { case network, external }
        let quota = PCCQuotaReached(resetDate: Date(timeIntervalSince1970: 2_000_000_000))
        let request = ConversionRequest(source: "nihongo")
        var appleResult: Result<ConversionBackend, Error> = .success(.privateCloudCompute)
        var selected: AIProvider = .openAI
        var keys: Set<AIProvider> = [.openAI, .google]
        var consent: Set<AIProvider> = [.openAI, .google]
        var sends: [(AIProvider, ConversionRequest)] = []
        var externalFails = false
        func convert() async throws -> ConversionBackend {
            try await PCCQuotaRouting.run {
                try appleResult.get()
            } onQuota: { blocked in
                guard let destination = PCCQuotaRouting.fallbackProviders(preferred: selected)
                    .first(where: { keys.contains($0) && consent.contains($0) }) else {
                    throw blocked
                }
                sends.append((destination, request))
                if externalFails { throw MockFailure.external }
                return .external(destination)
            }
        }

        var route = try await convert()
        expect(route == .privateCloudCompute && sends.isEmpty, "Apple must be used before quota")
        appleResult = .failure(quota)
        route = try await convert()
        expect(route == .external(.openAI), "Selected OpenAI must be preferred when both are ready")
        selected = .google
        route = try await convert()
        expect(route == .external(.google), "Selected Gemini must be preferred when both are ready")
        keys.remove(.google)
        route = try await convert()
        expect(route == .external(.openAI), "Missing key must skip Gemini")
        keys.insert(.google)
        consent.remove(.openAI)
        selected = .openAI
        route = try await convert()
        expect(route == .external(.google), "Missing consent must skip OpenAI")
        consent.remove(.google)
        do {
            _ = try await convert()
            fatalError("Quota without consent must stop")
        } catch let blocked as PCCQuotaReached {
            expect(blocked == quota, "Reset date must reach the caller")
        }
        expect(sends.count == 4 && sends.allSatisfy { $0.1 == request },
               "Blocked request must not be sent; fallback must receive the original request")
        consent.insert(.google)
        externalFails = true
        do {
            _ = try await convert()
            fatalError("External failure must propagate")
        } catch MockFailure.external {}
        expect(sends.count == 5, "External failures must not trigger another send")
        appleResult = .failure(MockFailure.network)
        do {
            _ = try await convert()
            fatalError("Network failure must propagate")
        } catch MockFailure.network {}
        expect(sends.count == 5, "Network failure must not send to external AI")
        appleResult = .success(.privateCloudCompute)
        route = try await convert()
        expect(route == .privateCloudCompute && sends.count == 5, "The next request must return to Apple after reset")
    }

    static func testPCCRomajiReading() {
        let examples: [(String, String)] = [
            ("nihongo", "にほんご"),
            ("hashi", "はし"),
            ("osameru", "おさめる"),
            ("kyou wa kitte wo kaita.", "きょう わ きって を かいた."),
            ("konnichiha", "こんにちは"),
            ("o-saka", "おーさか"),
            ("shimasit", "しましt"),
            ("thingu", "tひんぐ"),
            ("watashi123", "わたし123"),
            (".", "."),
            ("https://sumibi.com", "https://sumibi.com"),
            ("Sumibi wa benri", "すみび わ べんり"),
            ("日本語", "日本語"),
        ]
        for (source, expected) in examples {
            expect(PCCRomajiReading.convert(source) == expected, "PCC reading mismatch: \(source)")
        }
    }

    static func testAppleAIAvailabilityCopy() {
        expect(AppleAIAvailabilityCopy.requirements.contains("iOS 27")
               && AppleAIAvailabilityCopy.requirements.contains("Apple Intelligence対応iPhone"),
               "Apple AI requirements must state both OS and eligible hardware")
        expect(AppleAIAvailabilityCopy.olderOS.contains("iOS 27"), "Older OS guidance is missing")
        expect(AppleAIAvailabilityCopy.ineligible.contains("外部AI"), "Ineligible-device fallback guidance is missing")
        expect(AppleAIAvailabilityCopy.notReady.contains("設定"), "Temporary unavailability guidance is missing")
    }

    static func testPCCSettings(_ store: SharedSettingsStore, _ defaults: UserDefaults) {
        expect(store.loadPCCPreferred(), "PCC must be the default conversion destination")
        store.savePCCPreferred(false)
        expect(!store.loadPCCPreferred(), "PCC priority toggle did not persist")
        store.savePCCPreferred(true)

        let openAI = AIProvider.openAI.defaultEndpoint
        let google = AIProvider.google.defaultEndpoint
        defaults.set(openAI, forKey: "aiDataSharingConsentEndpoint")
        expect(store.hasAIDataSharingConsent(for: openAI), "Legacy consent was lost")
        expect(!store.hasAIDataSharingConsent(for: google), "Consent spread to another endpoint")
        store.saveAIDataSharingConsent(for: google)
        expect(store.hasAIDataSharingConsent(for: openAI)
               && store.hasAIDataSharingConsent(for: google), "Both endpoints must retain consent")
        store.revokeAIDataSharingConsent(for: openAI)
        expect(!store.hasAIDataSharingConsent(for: openAI)
               && store.hasAIDataSharingConsent(for: google), "Revoking one endpoint changed another")
        store.revokeAIDataSharingConsent()
        expect(!store.hasAIDataSharingConsent(for: google), "All consent was not revoked")

        expect(store.loadPCCConversionCount() == 0, "PCC usage count must start at zero")
        store.recordPCCConversion()
        expect(store.loadPCCConversionCount() == 1, "PCC usage count did not persist")
        expect(store.loadPCCChatCount() == 0, "PCC chat count must start at zero")
        store.recordPCCChat()
        expect(store.loadPCCChatCount() == 1, "PCC chat count did not persist")
        store.resetUsageStatistics()
        expect(store.loadPCCConversionCount() == 0, "PCC usage count did not reset")
        expect(store.loadPCCChatCount() == 0, "PCC chat count did not reset")
        expect(store.loadPCCDailyUsage().isEmpty, "PCC daily history did not reset")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 9 * 60 * 60)!
        let firstDay = ISO8601DateFormatter().date(from: "2026-11-15T14:00:00Z")!
        let secondDay = ISO8601DateFormatter().date(from: "2026-11-15T15:00:00Z")!
        let boundaryPrevious = ISO8601DateFormatter().date(from: "2026-11-15T14:59:59Z")!
        expect(PCCDailyUsage.dayKey(for: boundaryPrevious, calendar: calendar) == "2026-11-15"
               && PCCDailyUsage.dayKey(for: secondDay, calendar: calendar) == "2026-11-16",
               "PCC daily history did not roll over at local midnight")
        store.recordPCCConversion(at: firstDay, calendar: calendar)
        store.recordPCCChat(at: firstDay, calendar: calendar)
        store.recordPCCConversion(at: secondDay, calendar: calendar)
        store.recordPCCLimitReached(at: secondDay, calendar: calendar)
        store.recordPCCLimitReached(at: secondDay.addingTimeInterval(60), calendar: calendar)
        let days = store.loadPCCDailyUsage()
        expect(days.map(\.day) == ["2026-11-16", "2026-11-15"], "PCC daily dates or order are wrong")
        expect(days[0].conversionCount == 1 && days[0].chatCount == 0
               && days[0].totalCount == 1, "PCC second-day count is wrong")
        expect(days[0].limitReachedAt == secondDay, "PCC limit observation was not preserved")
        expect(days[0].lastQuotaCheckedAt == secondDay.addingTimeInterval(60),
               "PCC last quota check was not updated")
        expect(days[1].conversionCount == 1 && days[1].chatCount == 1
               && days[1].totalCount == 2, "PCC first-day count is wrong")
        let thirdDay = secondDay.addingTimeInterval(86_400)
        store.recordPCCQuotaObservation(isLimitReached: false, at: thirdDay, calendar: calendar)
        let statusOnly = store.loadPCCDailyUsage().first!
        expect(statusOnly.day == "2026-11-17" && statusOnly.totalCount == 0
               && statusOnly.lastQuotaCheckedAt == thirdDay && statusOnly.limitReachedAt == nil,
               "A quota check without conversions was not recorded")
        store.resetUsageStatistics()
        expect(store.loadPCCDailyUsage().isEmpty, "PCC daily history survived reset")
    }

    static func testGameSettings(_ store: SharedSettingsStore, _ defaults: UserDefaults) {
        expect(!store.loadKeyboardGameModeEnabled(), "Game mode must default to OFF")
        expect(store.loadKeyboardGameTheme() == .rpgDragon, "Default prototype must be the dragon")
        store.saveKeyboardGameTheme(.rpgDragon)
        expect(!store.loadKeyboardGameModeEnabled(), "Choosing a theme must not enable game mode")
        store.saveKeyboardGameModeEnabled(true)
        let reloaded = SharedSettingsStore(defaults: defaults)
        expect(reloaded.loadKeyboardGameModeEnabled(), "Game setting must persist")
        expect(reloaded.loadKeyboardGameTheme() == .rpgDragon, "Theme must persist")
        store.saveKeyboardGameTheme(.spaceLaser)
        expect(reloaded.loadKeyboardGameTheme() == .spaceLaser, "Spaceship theme must persist")
        expect(reloaded.loadKeyboardGameModeEnabled(), "Changing theme must preserve ON")
        store.saveKeyboardGameModeEnabled(false)
        expect(reloaded.loadKeyboardGameTheme() == .spaceLaser, "OFF must preserve the selected spaceship")
        store.saveKeyboardGameTheme(.rpgDragon)
        expect(!reloaded.loadKeyboardGameModeEnabled(), "Switching back must preserve OFF")
        store.saveKeyboardGameTheme(.persianCat)
        expect(reloaded.loadKeyboardGameTheme() == .persianCat, "Cat theme must persist")
        expect(!reloaded.loadKeyboardGameModeEnabled(), "Selecting cat must preserve OFF")
        for theme in [KeyboardGameTheme.rpgWizard] {
            store.saveKeyboardGameTheme(theme)
            expect(reloaded.loadKeyboardGameTheme() == theme, "New fantasy themes must persist")
            expect(!reloaded.loadKeyboardGameModeEnabled(), "New themes must preserve OFF")
            store.saveKeyboardGameModeEnabled(true)
            expect(reloaded.loadKeyboardGameTheme() == theme, "Enabling must preserve fantasy theme")
            store.saveKeyboardGameModeEnabled(false)
        }
        expect(KeyboardGameTheme.allCases.count == 4, "Only the four supported themes must be selectable")
        let cycle: [KeyboardGameTheme] = [.rpgDragon, .spaceLaser, .persianCat, .rpgWizard]
        expect(KeyboardGameTheme.allCases == cycle, "Picker and tap cycle must share the specified order")
        for enabled in [false, true] {
            store.saveKeyboardGameModeEnabled(enabled)
            store.saveKeyboardGameTheme(.rpgDragon)
            for index in 1...(cycle.count * 2) {
                store.saveKeyboardGameTheme(reloaded.loadKeyboardGameTheme().next)
                expect(reloaded.loadKeyboardGameTheme() == cycle[index % cycle.count], "Cycle must persist and wrap over two rounds")
                expect(reloaded.loadKeyboardGameModeEnabled() == enabled, "Cycling must not change ON/OFF")
            }
        }
        expect(KeyboardGameTheme(rawValue: "rpgArcher") == nil, "Removed archer remains selectable")
        for enabled in [false, true] {
            store.saveKeyboardGameModeEnabled(enabled)
            defaults.set("rpgArcher", forKey: "keyboardGameTheme")
            expect(reloaded.loadKeyboardGameTheme() == .rpgDragon, "Saved archer must fall back to dragon")
            expect(reloaded.loadKeyboardGameModeEnabled() == enabled, "Fallback must preserve ON/OFF")
            store.saveKeyboardGameTheme(reloaded.loadKeyboardGameTheme().next)
            expect(reloaded.loadKeyboardGameTheme() == .spaceLaser, "Tap after removed theme must use four-theme cycle")
        }
        expect(KeyboardGameTheme.rpgWizard.displayName == "魔法使いの白い魔法陣", "Picker must identify wizard")
        expect(KeyboardGameTheme.persianCat.displayName == "獲物を狙うペルシャ猫", "Picker must identify cat")
        expect(KeyboardGameTheme.spaceLaser.displayName == "宇宙船のレーザー砲", "Picker must identify spaceship")
        defaults.set("future-theme", forKey: "keyboardGameTheme")
        expect(reloaded.loadKeyboardGameTheme() == .rpgDragon, "Unknown themes must fall back safely")
        store.saveKeyboardGameModeEnabled(false)
        expect(!reloaded.loadKeyboardGameModeEnabled(), "OFF must persist without resetting the theme")
        store.saveKeyboardGameTheme(.rpgDragon)
    }

    static func testProposals(_ store: SharedSettingsStore) throws {
        let preset = ConversionPromptPreset(name: "PRIVATE_PRESET_NAME", prompt: "PRIVATE_PRESET_BODY")
        try store.saveProviderConfiguration(ProviderConfiguration(model: "gpt-5.6-terra"))
        let originalPrompts = ConversionPromptConfiguration(presets: [preset], activePresetID: preset.id)
        try store.saveConversionPromptConfiguration(originalPrompts)
        let original = store.loadSettingsChatSnapshot()
        let payload = try SettingsChatPayload.decode("""
        {"reply":"変更案です","changes":[
          {"setting":"model","value":"gpt-6-luna"},
          {"setting":"keyClickSoundEnabled","value":"false"}
        ]}
        """)
        _ = try original.applying(payload.changes)
        expect(store.loadSettingsChatSnapshot() == original, "A proposal must not save settings")
        try store.applySettingsChatChanges(payload.changes, basedOn: original)
        let updated = store.loadSettingsChatSnapshot()
        expect(updated.provider.model == "gpt-6-luna", "Model did not change")
        expect(!updated.keyClickSoundEnabled, "Sound did not change")
        expect(store.loadConversionPromptConfiguration() == originalPrompts, "Preset settings changed")
        expect(updated.provider.endpoint == original.provider.endpoint, "Endpoint changed")
        expect(updated.hapticFeedbackEnabled == original.hapticFeedbackEnabled, "Unrequested setting changed")

        expectFailure {
            try store.applySettingsChatChanges([SettingsChatChange(setting: .model, value: "custom-model")], basedOn: original)
        }
        expect(store.loadSettingsChatSnapshot() == updated, "A stale proposal changed settings")

        let invalidJSON = [
            #"{"reply":"変更します","changes":[{"setting":"timeout","value":"30"}]}"#,
            #"{"reply":"変更します","changes":[],"endpoint":"https://other.example"}"#,
            #"{"reply":"変更します","changes":[{"setting":"model","value":"custom","extra":true}]}"#,
            #"{"reply":"変更します","changes":[{"setting":"model","value":"a"},{"setting":"model","value":"b"}]}"#,
            #"{"reply":"変更します","changes":[{"setting":"keyClickSoundEnabled","value":false}]}"#,
            #"{"reply":"変更します","changes":[{"setting":"activePresetID","value":"none"}]}"#,
            #"{"reply":"変更します","changes":[{"setting":"model","value":"gpt-6-sol"},{"setting":"activePresetID","value":"none"}]}"#,
            #"{"reply":"変更しました","changes":[{"setting":"keyboardGameModeEnabled","value":"true"}]}"#,
            #"{"reply":"変更しました","changes":[{"setting":"keyboardGameTheme","value":"persianCat"}]}"#,
        ]
        for json in invalidJSON {
            expectFailure { _ = try SettingsChatPayload.decode(json) }
            expect(store.loadConversionPromptConfiguration() == originalPrompts, "Unsupported request changed presets")
        }
        for change in [
            SettingsChatChange(setting: .model, value: " "),
            SettingsChatChange(setting: .hapticFeedbackEnabled, value: "off"),
        ] {
            expectFailure { _ = try updated.applying([change]) }
            expectFailure {
                try store.applySettingsChatChanges([
                    SettingsChatChange(setting: .model, value: "gpt-6-sol"), change,
                ], basedOn: updated)
            }
            expect(store.loadSettingsChatSnapshot() == updated, "An invalid multi-setting plan partially saved")
        }

        try store.applySettingsChatChanges([
            SettingsChatChange(setting: .model, value: "gpt-5.6-terra"),
        ], basedOn: updated)
        expect(store.loadProviderConfiguration().model == "gpt-5.6-terra", "Explicit Terra choice was lost")
        let answer = try SettingsChatPayload.decode(#"{"reply":"現在のモデルです","changes":[]}"#)
        expect(answer.changes.isEmpty, "An informational answer contains changes")
    }

    static func testLegacyUsage(_ store: SharedSettingsStore, _ defaults: UserDefaults) throws {
        defaults.set(Data("""
        [{"model":"gpt-6-sol","conversionCount":7,"inputTokens":10,"cachedInputTokens":2,"outputTokens":4}]
        """.utf8), forKey: "usageStatistics")
        expect(store.loadUsageStatistics().first?.settingsChatCount == 0, "Legacy statistics did not decode")
        store.recordUsage(TokenUsage(inputTokens: 20, outputTokens: 8), model: "gpt-6-sol", isSettingsChat: true)
        let stats = store.loadUsageStatistics().first!
        expect(stats.conversionCount == 7, "Chat was counted as a conversion")
        expect(stats.settingsChatCount == 1, "Chat count was not added")
        expect(stats.inputTokens == 30 && stats.outputTokens == 12, "Chat tokens were not included")
        store.resetUsageStatistics()
        let reset = store.loadUsageStatistics().first!
        expect(reset.conversionCount == 0 && reset.settingsChatCount == 0 && reset.totalTokens == 0,
               "Usage reset did not include chat")
    }

    static func testProviders(_ store: SharedSettingsStore, _ defaults: UserDefaults) throws {
        expect(store.loadProviderConfiguration(for: .google).model == GeminiModelOption.economy.rawValue,
               "Google did not default to the affordable model")
        expect(GeminiModelOption.recommendedCases == [.economy]
               && GeminiModelOption.recommendedSelection(for: GeminiModelOption.economy.rawValue) == .economy
               && GeminiModelOption.recommendedSelection(for: GeminiModelOption.quality.rawValue) == nil
               && GeminiModelOption.recommendedSelection(for: GeminiModelOption.legacyFlashLite.rawValue) == nil,
               "Google recommendations did not preserve older models as custom selections")
        defaults.set(Data(#"{"endpoint":"https://api.openai.com","model":"gpt-5.6-terra"}"#.utf8),
                     forKey: "providerConfiguration")
        let oldOpenAI = store.loadProviderConfiguration()
        expect(oldOpenAI.provider == .openAI && oldOpenAI.model == "gpt-5.6-terra",
               "Legacy OpenAI configuration changed during upgrade")
        defaults.set(Data(#"{"endpoint":"https://compatible.example/v1","model":"custom"}"#.utf8),
                     forKey: "providerConfiguration")
        expect(store.loadProviderConfiguration().provider == .other,
               "Legacy custom endpoint became OpenAI")
        defaults.set(Data(#"{"endpoint":"https://generativelanguage.googleapis.com/v1beta/openai","model":"gemini-3.6-flash"}"#.utf8),
                     forKey: "providerConfiguration")
        expect(store.loadProviderConfiguration().provider == .google,
               "Legacy Google-compatible endpoint lost its provider")
        defaults.set(Data(#"{"endpoint":"https://compatible.example/v1","model":"custom"}"#.utf8),
                     forKey: "providerConfiguration")
        defaults.set(Data("""
        [{"model":"custom","conversionCount":1,"inputTokens":2,"cachedInputTokens":0,"outputTokens":1}]
        """.utf8), forKey: "usageStatistics")
        expect(store.loadUsageStatistics().first?.provider == .other,
               "Legacy custom-endpoint usage was attributed to OpenAI")
        try store.saveProviderConfiguration(oldOpenAI)
        expect(store.loadUsageStatistics().first?.provider == .other,
               "Switching providers reattributed legacy usage")
        try store.saveProviderConfiguration(ProviderConfiguration(
            endpoint: AIProvider.google.defaultEndpoint,
            model: GeminiModelOption.quality.rawValue, provider: .google
        ))
        expect(store.loadProviderConfiguration(for: .openAI).model == "gpt-5.6-terra",
               "Switching provider lost the previous model")
        expect(store.loadProviderConfiguration(for: .google).model == GeminiModelOption.quality.rawValue,
               "Google model was not retained")
        try store.saveProviderConfiguration(ProviderConfiguration(
            endpoint: AIProvider.google.defaultEndpoint,
            model: GeminiModelOption.legacyFlashLite.rawValue, provider: .google
        ))
        expect(store.loadProviderConfiguration(for: .google).model == GeminiModelOption.legacyFlashLite.rawValue,
               "Existing Flash-Lite selection was silently changed")
        try store.saveProviderConfiguration(oldOpenAI)
        defaults.removeObject(forKey: "usageStatistics")

        let introductoryDate = ISO8601DateFormatter().date(from: "2026-11-07T00:00:00Z")!
        store.recordUsage(TokenUsage(inputTokens: 1_000_000, outputTokens: 1_000_000),
                          model: GeminiModelOption.quality.rawValue, provider: .google,
                          at: introductoryDate)
        store.recordUsage(TokenUsage(inputTokens: 10, outputTokens: 10),
                          model: GeminiModelOption.quality.rawValue, provider: .other)
        let rows = store.loadUsageStatistics()
        let google = rows.first { $0.provider == .google }!
        let other = rows.first { $0.provider == .other }!
        expect(google.estimatedCostUSD == Decimal(string: "12"), "Argon introductory rate incorrect")
        expect(other.estimatedCostUSD == nil, "Unknown provider inherited Google's price")
        expect(google.id != other.id, "Provider and model usage were merged")
        store.recordUsage(TokenUsage(inputTokens: 1_000_000, outputTokens: 1_000_000),
                          model: GeminiModelOption.economy.rawValue, provider: .google,
                          at: introductoryDate)
        expect(store.loadUsageStatistics().first { $0.model == GeminiModelOption.economy.rawValue }?
               .estimatedCostUSD == Decimal(string: "4.5"), "Flash paid rate incorrect")
        store.recordUsage(TokenUsage(inputTokens: 1_000_000, outputTokens: 1_000_000),
                          model: GeminiModelOption.legacyFlashLite.rawValue, provider: .google)
        expect(store.loadUsageStatistics().first { $0.model == GeminiModelOption.legacyFlashLite.rawValue }?
               .estimatedCostUSD == Decimal(string: "2.8"), "Legacy Flash-Lite rate was lost")
        let beforePriceChange = ISO8601DateFormatter().date(from: "2026-11-30T23:00:00Z")!
        let afterPriceChange = ISO8601DateFormatter().date(from: "2026-12-01T01:00:00Z")!
        store.resetUsageStatistics()
        store.recordUsage(TokenUsage(inputTokens: 1_000_000, outputTokens: 1_000_000),
                          model: GeminiModelOption.quality.rawValue, provider: .google,
                          at: beforePriceChange)
        store.recordUsage(TokenUsage(inputTokens: 1_000_000, outputTokens: 1_000_000),
                          model: GeminiModelOption.quality.rawValue, provider: .google,
                          at: afterPriceChange)
        expect(store.loadUsageStatistics().first { $0.provider == .google && $0.model == GeminiModelOption.quality.rawValue }?
               .estimatedCostUSD == Decimal(string: "36"),
               "Google history was repriced after introductory pricing ended")
        store.recordUsage(TokenUsage(inputTokens: 1_000_000, outputTokens: 1_000_000),
                          model: GeminiModelOption.economy.rawValue, provider: .google,
                          at: ISO8601DateFormatter().date(from: "2027-01-01T01:00:00Z")!)
        expect(store.loadUsageStatistics().first { $0.model == GeminiModelOption.economy.rawValue }?
               .estimatedCostUSD == Decimal(string: "9"), "Flash standard rate incorrect")
        store.recordUsage(TokenUsage(inputTokens: 20, outputTokens: 5, unitemizedTokens: 3),
                          model: GeminiModelOption.quality.rawValue, provider: .google)
        let ambiguous = store.loadUsageStatistics().first {
            $0.provider == .google && $0.model == GeminiModelOption.quality.rawValue
        }
        expect(ambiguous?.unitemizedTokens == 3 && ambiguous?.estimatedCostUSD == nil,
               "Unitemized Google usage was silently priced")
        let googleSnapshot = SettingsChatSnapshot(
            provider: ProviderConfiguration(endpoint: AIProvider.google.defaultEndpoint,
                                            model: GeminiModelOption.quality.rawValue, provider: .google),
            hapticFeedbackEnabled: true, conversionCompletionHapticEnabled: true,
            keyClickSoundEnabled: true
        )
        let modelContext = try googleSnapshot.contextJSON()
        let context = try JSONSerialization.jsonObject(with: Data(modelContext.utf8)) as! [String: Any]
        let choices = context["modelChoices"] as! [[String: Any]]
        expect(context["model"] as? String == GeminiModelOption.quality.rawValue
               && choices.compactMap { $0["modelID"] as? String } == [GeminiModelOption.economy.rawValue],
               "Google chat choices differ from the recommended picker")
        let retainedArgon = try googleSnapshot.applying([SettingsChatChange(
            setting: .model, value: GeminiModelOption.quality.rawValue
        )])
        expect(retainedArgon.provider.model == GeminiModelOption.quality.rawValue,
               "Google chat discarded the previously selected Argon model")
        let selectedFlash = try googleSnapshot.applying([SettingsChatChange(
            setting: .model, value: GeminiModelOption.economy.rawValue
        )])
        expect(selectedFlash.provider.model == GeminiModelOption.economy.rawValue,
               "Google chat could not switch to the recommended model")
        do {
            _ = try googleSnapshot.applying([SettingsChatChange(setting: .model, value: "gemini-3.8-flash")])
            preconditionFailure("Google chat accepted a model outside the recommended choice")
        } catch SettingsChatError.invalidProposal {}
        store.resetUsageStatistics()
    }

    static func testGeminiAgeGate(_ store: SharedSettingsStore) async throws {
        let google = URL(string: AIProvider.google.defaultEndpoint)!
        let openAI = URL(string: AIProvider.openAI.defaultEndpoint)!
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        expect(!store.canUseExternalAI(for: google), "Missing age confirmation must block Gemini")
        expect(store.canUseExternalAI(for: openAI), "Age gate must not affect OpenAI")
        expect(GeminiAgeGate.applies(to: URL(string: "https://GENERATIVELANGUAGE.GOOGLEAPIS.COM./v1beta/openai")!),
               "Custom endpoint must not bypass the gate via a DNS alias spelling")
        store.saveGeminiAgeRange(lowerBound: 17, at: now)
        expect(!store.hasGeminiAdultConfirmation(at: now), "Under 18 must be rejected")
        store.saveGeminiAgeRange(lowerBound: 18, at: now)
        expect(store.hasGeminiAdultConfirmation(at: now), "18 must be accepted")
        expect(!store.hasGeminiAdultConfirmation(at: now.addingTimeInterval(GeminiAgeGate.confirmationLifetime)),
               "Expired confirmation must be rejected")
        expect(!store.hasGeminiAdultConfirmation(at: now.addingTimeInterval(-1)),
               "Clock rollback must fail closed")
        store.saveGeminiAgeRange(lowerBound: nil)
        expect(!store.hasGeminiAdultConfirmation(at: now), "Unknown age must clear previous approval")

        let network = URLSessionConfiguration.ephemeral
        network.protocolClasses = [MockChatProtocol.self]
        let session = URLSession(configuration: network)
        defer { session.invalidateAndCancel() }
        MockChatProtocol.handler = { _ in preconditionFailure("Gemini must not receive a request without confirmation") }
        let client = OpenAICompatibleClient(configuration: OpenAICompatibleConfiguration(
            endpoint: google, model: GeminiModelOption.economy.rawValue, apiKey: "TEST_KEY"
        ), session: session, geminiAdultConfirmed: { false })
        do {
            _ = try await client.convert(ConversionRequest(source: "nihongo"))
            preconditionFailure("Unconfirmed conversion returned")
        } catch OpenAICompatibleClientError.geminiAgeConfirmationRequired {}
        do {
            _ = try await client.chatForSettings(messages: [], snapshot: store.loadSettingsChatSnapshot())
            preconditionFailure("Unconfirmed chat returned")
        } catch OpenAICompatibleClientError.geminiAgeConfirmationRequired {}
    }

    static func testGoogleTransport(_ store: SharedSettingsStore) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockChatProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        for option in GeminiModelOption.allCases {
            let client = OpenAICompatibleClient(configuration: OpenAICompatibleConfiguration(
                endpoint: URL(string: AIProvider.google.defaultEndpoint)!,
                model: option.rawValue, apiKey: "GOOGLE_TEST_KEY"
            ), session: session, geminiAdultConfirmed: { true })
            MockChatProtocol.handler = { request in
                expect(request.url?.absoluteString ==
                       "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
                       "Google OpenAI-compatible path is wrong")
                expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer GOOGLE_TEST_KEY",
                       "Google key was not sent as Bearer token")
                let body = try JSONSerialization.jsonObject(with: requestBody(request)) as! [String: Any]
                expect(body["model"] as? String == option.rawValue, "Google model was changed")
                expect(body["verbosity"] == nil && body["reasoning_effort"] as? String ==
                       (option == .quality ? "low" : "minimal"),
                       "Google thinking settings are wrong")
                expect((body["temperature"] as? Double) == (option == .economy ? 1 : nil),
                       "Google temperature settings are wrong")
                let messages = body["messages"] as? [[String: String]] ?? []
                let prompt = messages.first?["content"] ?? ""
                if prompt.contains("# 役割") {
                    let format = body["response_format"] as? [String: Any]
                    expect(format?["type"] as? String == "json_schema",
                           "Gemini settings chat did not request structured JSON")
                } else {
                    expect(body["response_format"] == nil,
                           "Gemini conversion unexpectedly requested the chat schema")
                }
                let answer = prompt.contains("# 役割")
                    ? #"{"reply":"Googleで利用できます","changes":[]}"#
                    : prompt.contains("最大12件")
                        ? #"{"candidates":["橋","箸","端"]}"#
                        : #"{"candidates":["日本語"]}"#
                return try JSONSerialization.data(withJSONObject: [
                    "model": option.rawValue,
                    "choices": [["message": ["role": "assistant", "content": answer]]],
                    "usage": ["prompt_tokens": 20, "completion_tokens": 5,
                              "total_tokens": option == .economy ? 28 : 25,
                              "prompt_tokens_details": ["cached_tokens": 4]],
                ])
            }
            let result = try await client.convert(ConversionRequest(source: "nihongo"))
            expect(result.candidates == ["日本語"], "Google-compatible conversion failed")
            expect(result.usage?.inputTokens == 20 && result.usage?.cachedInputTokens == 4
                   && result.usage?.outputTokens == 5, "Google-compatible usage was not decoded")
            expect(result.usage?.unitemizedTokens == (option == .economy ? 3 : 0),
                   "Unitemized Google tokens were discarded")
            let additional = try await client.convert(ConversionRequest(source: "hashi", mode: .additional))
            expect(additional.candidates == ["橋", "箸", "端"], "Google additional candidates failed")
            let snapshot = SettingsChatSnapshot(
                provider: ProviderConfiguration(endpoint: AIProvider.google.defaultEndpoint,
                                                model: option.rawValue, provider: .google),
                hapticFeedbackEnabled: true, conversionCompletionHapticEnabled: true,
                keyClickSoundEnabled: true
            )
            let chat = try await client.chatForSettings(
                messages: [SettingsChatMessage(role: .user, content: "使い方は？")], snapshot: snapshot
            )
            let payload = try SettingsChatPayload.decode(chat.content)
            expect(payload.reply == "Googleで利用できます" && payload.changes.isEmpty,
                   "Google settings chat failed")
        }
    }

    static func testTransport(_ store: SharedSettingsStore) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockChatProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = OpenAICompatibleClient(configuration: OpenAICompatibleConfiguration(
            endpoint: URL(string: "https://api.openai.com")!, model: "gpt-6-sol", apiKey: "TEST_ONLY_KEY"
        ), session: session)
        let snapshot = store.loadSettingsChatSnapshot()
        MockChatProtocol.handler = { request in
            expect(request.url?.path == "/v1/chat/completions", "Wrong endpoint")
            expect(request.timeoutInterval == 15, "Chat timeout is not fixed at 15 seconds")
            expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer TEST_ONLY_KEY", "Missing authentication")
            let data = try requestBody(request)
            let bodyText = String(decoding: data, as: UTF8.self)
            expect(!bodyText.contains("TEST_ONLY_KEY"), "API key leaked into the messages")
            expect(!bodyText.contains("PRIVATE_PRESET_BODY"), "Preset text leaked into chat context")
            expect(!bodyText.contains("PRIVATE_PRESET_NAME"), "Preset name leaked into chat context")
            let context = try JSONSerialization.jsonObject(with: Data(snapshot.contextJSON().utf8)) as! [String: Any]
            expect(context["presets"] == nil && context["activePresetID"] == nil, "Preset context remains enabled")
            expect(!bodyText.contains("PRIVATE_DICTIONARY"), "Dictionary leaked into chat context")
            let body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            let format = body["response_format"] as? [String: Any]
            expect(format?["type"] as? String == "json_schema", "OpenAI structured output schema missing")
            let definition = format!["json_schema"] as! [String: Any]
            let schema = definition["schema"] as! [String: Any]
            let properties = schema["properties"] as! [String: Any]
            let changes = properties["changes"] as! [String: Any]
            let items = changes["items"] as! [String: Any]
            let itemProperties = items["properties"] as! [String: Any]
            let setting = itemProperties["setting"] as! [String: Any]
            let allowed = setting["enum"] as! [String]
            expect(allowed.count == 4 && !allowed.contains("activePresetID"), "Preset action remains in schema")
            expect(body["reasoning_effort"] as? String == "none", "Existing model options lost")
            return try response(content: #"{"reply":"候補です","changes":[{"setting":"model","value":"gpt-6-luna"}]}"#)
        }
        store.saveUserDictionary("PRIVATE_DICTIONARY")
        let completion = try await client.chatForSettings(
            messages: [SettingsChatMessage(role: .user, content: "安いモデルにして")], snapshot: snapshot
        )
        expect(completion.usage?.totalTokens == 14, "Usage did not decode")
        let decoded = try SettingsChatPayload.decode(completion.content)
        expect(decoded.changes.first?.value == "gpt-6-luna",
               "Structured reply did not decode")

        MockChatProtocol.handler = { request in
            let body = try JSONSerialization.jsonObject(with: requestBody(request)) as! [String: Any]
            let messages = body["messages"] as! [[String: String]]
            let instructions = messages.first!["content"]!
            expect(instructions.contains("modelChoices"), "Model catalog missing from chat context")
            for option in ModelOption.allCases {
                expect(instructions.contains(option.displayName), "Picker choice missing from chat context")
                if let modelID = option.modelID {
                    expect(instructions.contains(modelID), "Picker model ID missing from chat context")
                }
                if let summary = option.summary {
                    expect(instructions.contains(summary), "Picker description missing from chat context")
                }
            }
            expect(instructions.contains("changesは空"), "Model-list questions could request changes")
            expect(instructions.contains("利用可能モデル一覧を取得したものではありません"),
                   "Model catalog could be mistaken for verified API availability")
            return try response(content: #"{"reply":"GPT-6 Sol、GPT-6 Luna、自由入力を選べます。API側の利用可否は未確認です。","changes":[]}"#)
        }
        let beforeList = store.loadSettingsChatSnapshot()
        let listCompletion = try await client.chatForSettings(
            messages: [SettingsChatMessage(role: .user, content: "使えるモデルの一覧を見たい")],
            snapshot: beforeList
        )
        let listPayload = try SettingsChatPayload.decode(listCompletion.content)
        expect(listPayload.changes.isEmpty, "Model-list answer contains settings changes")
        expect(store.loadSettingsChatSnapshot() == beforeList, "Model-list answer changed saved settings")

        MockChatProtocol.handler = { request in
            let body = try JSONSerialization.jsonObject(with: requestBody(request)) as! [String: Any]
            let messages = body["messages"] as! [[String: String]]
            expect(messages.first!["content"]!.contains("「文体プリセット」を開く"),
                   "Preset request is not redirected to the settings screen")
            return try response(content: #"{"reply":"前の設定画面へ戻って「文体プリセット」を開いてください。","changes":[]}"#)
        }
        let presetAnswer = try await client.chatForSettings(
            messages: [SettingsChatMessage(role: .user, content: "論文スタイルに切り替えて")], snapshot: snapshot
        )
        let presetPayload = try SettingsChatPayload.decode(presetAnswer.content)
        expect(presetPayload.changes.isEmpty,
               "Preset guidance contains settings changes")

        let compatible = OpenAICompatibleClient(configuration: OpenAICompatibleConfiguration(
            endpoint: URL(string: "https://compatible.example/v1")!, model: "custom-model", apiKey: nil
        ), session: session)
        MockChatProtocol.handler = { request in
            let body = try JSONSerialization.jsonObject(with: requestBody(request)) as! [String: Any]
            expect(body["response_format"] == nil, "Unsupported schema forced on compatible service")
            expect(body["reasoning_effort"] == nil, "Model-specific options forced on free-input model")
            return try response(content: #"{"reply":"説明です","changes":[]}"#)
        }
        _ = try await compatible.chatForSettings(messages: [], snapshot: snapshot)

        MockChatProtocol.handler = { request in
            let body = try JSONSerialization.jsonObject(with: requestBody(request)) as! [String: Any]
            expect(body["response_format"] == nil, "Conversion contract was changed")
            return try response(content: #"{"candidates":["タリーズ"]}"#)
        }
        let conversion = try await client.convert(ConversionRequest(source: "tari-zu"))
        expect(conversion.candidates == ["タリーズ"], "Existing conversion no longer works")
    }

    static func response(content: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "model": "gpt-6-sol",
            "choices": [["message": ["role": "assistant", "content": content]]],
            "usage": ["prompt_tokens": 10, "completion_tokens": 4],
        ])
    }

    static func testUsageContext(_ store: SharedSettingsStore) throws {
        let now = ISO8601DateFormatter().date(from: "2026-10-05T03:00:00Z")!
        let rows = [
            ModelUsageStatistics(model: "gpt-6-sol", conversionCount: 7, settingsChatCount: 3,
                                 inputTokens: 500_000, collectionStartedAt: now.addingTimeInterval(-10 * 86_400)),
            ModelUsageStatistics(model: "custom-model", conversionCount: 2, inputTokens: 100,
                                 collectionStartedAt: now.addingTimeInterval(-5 * 86_400)),
            ModelUsageStatistics(model: "gpt-5.6-terra", inputTokens: 10, cachedInputTokens: 5, outputTokens: 2),
        ]
        let context = SettingsChatUsageContext(statistics: rows,
                                              appleAIConversionCount: 8, appleAIChatCount: 2,
                                              capturedAt: now,
                                              timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        let data = Data(try context.contextJSON().utf8)
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        expect(object["capturedAt"] as? String == "2026-10-05T12:00:00.000+09:00", "Local captured time missing")
        expect(object["timeZone"] as? String == "Asia/Tokyo", "Time zone missing")
        expect(object["utcOffsetSeconds"] as? Int == 32_400, "UTC offset missing")
        expect(object["currency"] as? String == "USD", "Cost currency missing")
        expect(object["appleAIConversionCount"] as? Int == 8, "Apple AI conversion count missing")
        expect(object["appleAIChatCount"] as? Int == 2, "Apple AI chat count missing")
        let models = object["models"] as! [[String: Any]]
        for (row, model) in zip(rows, models) {
            let serialized = model["estimatedCostUSD"] as? String
            expect(serialized == row.estimatedCostUSD.map { NSDecimalNumber(decimal: $0).stringValue },
                   "Chat cost differs from the existing usage calculation")
        }
        expect(models[0]["estimatedCostUSD"] as? String == "1", "Fixed evaluation fixture cost should be 1 USD")
        expect(models[0]["settingsChatCount"] as? Int == 3, "Chat count not sent")
        expect(models[1]["estimatedCostUSD"] is NSNull, "Unknown price was not explicit null")
        expect(models[2]["collectionStartedAt"] is NSNull, "Unknown start time was fabricated")
        expect(object["modelsWithUnknownCost"] as? [String] == ["custom-model"], "Unknown-price models missing")
        let known = rows.compactMap(\.estimatedCostUSD).reduce(Decimal.zero, +)
        expect(object["knownCostSubtotalUSD"] as? String == NSDecimalNumber(decimal: known).stringValue,
               "Known subtotal includes unknown prices")
        expect(object["forecast"] == nil && object["dailyCost"] == nil, "App must not precompute the LLM forecast")

        let empty = try JSONSerialization.jsonObject(with: Data(SettingsChatUsageContext(
            statistics: [], capturedAt: now
        ).contextJSON().utf8)) as! [String: Any]
        expect((empty["models"] as! [Any]).isEmpty, "Empty usage was fabricated")
        expect(empty["knownCostSubtotalUSD"] as? String == "0", "Empty subtotal incorrect")

        let reset = store.loadUsageStatistics()
        let before = store.loadSettingsChatSnapshot()
        _ = try SettingsChatUsageContext(statistics: reset).contextJSON()
        expect(store.loadUsageStatistics() == reset && store.loadSettingsChatSnapshot() == before,
               "Reading usage context changed saved data")
        expect(reset.allSatisfy { $0.totalTokens == 0 }, "Reset test statistics were not retained")

        for start in [now, now.addingTimeInterval(-60), now.addingTimeInterval(60)] {
            let short = SettingsChatUsageContext(statistics: [
                ModelUsageStatistics(model: "gpt-6-sol", collectionStartedAt: start),
            ], capturedAt: now)
            let json = try JSONSerialization.jsonObject(with: Data(short.contextJSON().utf8)) as! [String: Any]
            let model = (json["models"] as! [[String: Any]])[0]
            expect(model["estimatedCostUSD"] as? String == "0", "Recorded zero became unknown")
            expect(model["collectionStartedAt"] is String, "Short/future timestamp was discarded")
        }
    }

    static func testConsultationTransport(_ store: SharedSettingsStore) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockChatProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = OpenAICompatibleClient(configuration: OpenAICompatibleConfiguration(
            endpoint: URL(string: "https://api.openai.com")!, model: "gpt-6-sol", apiKey: "TEST_ONLY_KEY"
        ), session: session)
        let snapshot = store.loadSettingsChatSnapshot()
        let now = ISO8601DateFormatter().date(from: "2026-10-05T03:00:00Z")!
        let gameEnabled = store.loadKeyboardGameModeEnabled()
        let gameTheme = store.loadKeyboardGameTheme()
        let fixedUsage = SettingsChatUsageContext(statistics: [
            ModelUsageStatistics(model: "gpt-6-sol", inputTokens: 500_000,
                                 collectionStartedAt: now.addingTimeInterval(-10 * 86_400)),
        ], capturedAt: now, timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        var history: [SettingsChatMessage] = []
        for (question, reply) in [
            ("今どれくらい費用がかかっていますか？", "記録された概算は1 USDです。"),
            ("今後15日でどれくらい費用がかかりそうですか？", "同じペースなら追加約1.5 USDです。"),
            ("では30日なら？", "追加約3 USDです。"),
            ("2倍使ったら今後1週間は？", "追加約1.4 USDです。"),
            ("範囲だけ変換するには？", "ローマ字だけを選択して「範囲を変換」を押してください。"),
            ("遊び心のあるキーボードについて教えて", "打鍵でエネルギーをため、変換で放出する任意のゲーム風演出です。設定からONにできます。"),
            ("どんなキャラクターを選べる？", "ドラゴン、宇宙船、ペルシャ猫、魔法使いの4種類を選べます。"),
            ("猫にして", "前の設定画面の「遊び心のあるキーボード」でテーマから「獲物を狙うペルシャ猫」を選んでください。未使用ならゲーム演出もONにしてください。"),
            ("猫の決めポーズでキーボードは高くなる？", "高さは変わりません。候補帯右端から下方向へキーの上に重ねて表示し、重なったキーも操作できます。"),
            ("キャラクターをタップするとどうなる？", "候補バー左端のキャラクターをタップすると次のテーマへ切り替わり、一周すると最初に戻ります。"),
            ("遊ぶと料金や変換精度は変わる？", "演出自体では追加API通信は発生せず、変換結果や料金は変わりません。ただし通常の変換・相談にはAPI利用料金が発生します。"),
            ("動かないのはなぜ？", "ゲーム演出のON/OFFと、iOSの「視差効果を減らす」を確認してください。ここでは現在の設定は確認できません。"),
            ("ゲーム演出をOFFにして", "前の設定画面へ戻り「遊び心のあるキーボード」の「ゲーム演出」をOFFにしてください。"),
        ] {
            history.append(SettingsChatMessage(role: .user, content: question))
            let expectedHistoryCount = history.count
            MockChatProtocol.handler = { request in
                let data = try requestBody(request)
                let text = String(decoding: data, as: UTF8.self)
                expect(!text.contains("TEST_ONLY_KEY") && !text.contains("PRIVATE_DICTIONARY")
                       && !text.contains("PRIVATE_PRESET_NAME") && !text.contains("PRIVATE_PRESET_BODY"),
                       "Private data was included in the consultation")
                let body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
                let messages = body["messages"] as! [[String: String]]
                expect(messages.count == expectedHistoryCount + 1, "Conversation history lost")
                expect(messages.last?["content"] == question, "Arbitrary question changed")
                let instructions = messages.first!["content"]!
                for required in ["<operation_guide>", "<examples>", "<usage_context>",
                                 "未来の見積もりはあなた自身が統計から計算", "固定30日の回答にしない",
                                 "今回渡されたusage_contextの最新統計", "changesを空", "1日未満",
                                 "実際の請求", "範囲を直す", "範囲を変換", "音声入力の誤り", "tari-zu = タリーズ",
                                 "ゲーム演出のON/OFF・テーマ変更もチャットからの変更対象外",
                                 "初期設定はOFF", "速く打つほど強くたまる", "徐々に減る",
                                 "ピンクのボール", "約2秒", "白い魔法陣", "視差効果を減らす",
                                 "追加のAPI通信も発生しない", "現在の状態を推測しない",
                                 "通常の文字キーでは切り替わらない",
                                 "候補帯右端から下方向にキーの上へ重ねて表示",
                                 "キーボード上部に余白を追加せず、高さも変えない",
                                 "猫に重なったキーも操作できる"] {
                    expect(instructions.contains(required), "Consultation instructions missing: \(required)")
                }
                let themeNames = KeyboardGameTheme.allCases.map(\.displayName)
                expect(!instructions.contains("弓使い") && !instructions.contains("5テーマ"),
                       "Consultation still advertises the removed theme")
                expect(!instructions.contains("キーボード上部の余白が増える"),
                       "Consultation still describes the removed cat top margin")
                let themeLines = instructions.components(separatedBy: "\n").filter { $0.hasPrefix("・") }
                expect(themeLines.count == themeNames.count, "Theme catalog duplicated or incomplete")
                for (line, name) in zip(themeLines, themeNames) {
                    expect(line.hasPrefix("・\(name)：") && line.count > name.count + 2,
                           "Theme names, descriptions or cycle order differ from picker")
                }
                let usageJSON = instructions.components(separatedBy: "<usage_context>\n").last!
                    .components(separatedBy: "\n</usage_context>").first!
                let usage = try JSONSerialization.jsonObject(with: Data(usageJSON.utf8)) as! [String: Any]
                let model = (usage["models"] as! [[String: Any]])[0]
                expect(model["estimatedCostUSD"] as? String == "1", "Real fixture confused with example")
                expect(request.timeoutInterval == 15, "Consultation timeout changed")
                return try response(content: String(decoding: JSONSerialization.data(withJSONObject: [
                    "reply": reply, "changes": [],
                ]), as: UTF8.self))
            }
            let completion = try await client.chatForSettings(messages: history, snapshot: snapshot,
                                                              usageContext: fixedUsage)
            let payload = try SettingsChatPayload.decode(completion.content)
            expect(payload.changes.isEmpty, "Informational mock answer contained settings changes")
            expect(store.loadSettingsChatSnapshot() == snapshot, "Consultation changed settings")
            expect(store.loadKeyboardGameModeEnabled() == gameEnabled
                   && store.loadKeyboardGameTheme() == gameTheme, "Consultation changed game settings")
            history.append(SettingsChatMessage(role: .assistant, content: completion.content))
        }
    }

    static func requestBody(_ request: URLRequest) throws -> Data {
        if let data = request.httpBody { return data }
        let stream = request.httpBodyStream!
        stream.open()
        defer { stream.close() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let length = stream.read(&buffer, maxLength: buffer.count)
            if length <= 0 { break }
            result.append(buffer, count: length)
        }
        return result
    }
}

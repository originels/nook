import SwiftUI

#if !APPSTORE

/// Multi-AI Quotas (5h & 7d), Live App Auto-Detection & Token/Cost Breakdown (`Nook Hub`).
struct HubAIUsageSection: View {
    @ObservedObject private var usage = AIUsageManager.shared
    @ObservedObject private var appState = AppState.shared
    @State private var period: CostPeriod = .sevenDays

    enum CostPeriod: String, CaseIterable, Identifiable {
        case day        = "24 h"
        case sevenDays  = "7 jours"
        case thirtyDays = "30 jours"
        var id: String { rawValue }
    }

    private var focusedProvider: AIProviderID {
        usage.selectedDetailProvider ?? usage.activeAIProvider ?? .antigravity
    }

    private var focusedSnap: AIProviderSnapshot {
        usage.snapshots[focusedProvider] ?? usage.antigravitySnapshot
    }

    private var periodStats: [AIModelUsageStat] {
        switch period {
        case .day:        return usage.modelStats24h
        case .sevenDays:  return usage.modelStats7d
        case .thirtyDays: return usage.modelStats30d
        }
    }

    private var totalTokensInPeriod: Int {
        periodStats.reduce(0) { $0 + $1.totalTokens }
    }

    private var totalCostInPeriod: Double {
        periodStats.reduce(0) { $0 + $1.estimatedCostUSD }
    }

    private var totalRequestsToday: Int {
        usage.orderedHubSnapshots.reduce(0) { $0 + $1.promptsToday }
    }

    private var activeLiveCount: Int {
        usage.orderedHubSnapshots.filter { $0.sessionState.isLive }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Top KPI row
            HStack(spacing: 12) {
                HubStatCard(
                    label: "App détectée",
                    value: usage.activeAIProvider?.shortName ?? "En veille",
                    note: usage.activeAIContextLabel.isEmpty ? "Détection automatique active" : usage.activeAIContextLabel
                )
                HubStatCard(
                    label: "Sessions actives",
                    value: "\(activeLiveCount)",
                    note: "\(focusedSnap.id.displayName) · \(focusedSnap.percentageLabel)"
                )
                HubStatCard(
                    label: "Requêtes aujourd’hui",
                    value: "\(totalRequestsToday)",
                    note: "Tous assistants détectés"
                )
                HubStatCard(
                    label: "Coût équiv. (\(period.rawValue))",
                    value: AICostPricing.formatUSD(totalCostInPeriod),
                    note: "\(AICostPricing.formatTokens(totalTokensInPeriod)) tokens réels"
                )
            }

            // Multi-Provider Grid
            let columns = [GridItem(.adaptive(minimum: 250, maximum: 380), spacing: 12)]
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(usage.orderedHubSnapshots) { snap in
                    providerCard(snap)
                }
            }

            // Focused Provider Dual-Window Breakdown (5h & 7d)
            focusedWindowsCard(for: focusedSnap)

            // Encoche & Calibration Settings
            settingsCard

            // Multi-Provider Model Token & Cost Breakdown
            costBreakdownCard
        }
    }

    // MARK: - Provider Summary Card

    private func providerCard(_ snap: AIProviderSnapshot) -> some View {
        let isFocused = (snap.id == focusedProvider)
        let isActiveApp = (usage.activeAIProvider == snap.id)
        let active = snap.hasActivity || snap.sessionState.isLive
        let tint = Color(hex: active
                         ? AICostPricing.severityHex(for: snap.primaryFraction, active: true)
                         : snap.id.brandColorHex)

        return Button {
            usage.selectedDetailProvider = snap.id
        } label: {
            HubCard(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        AISpeedometerGauge(
                            provider: snap.id,
                            fraction: snap.primaryFraction,
                            accentColor: tint,
                            lineWidth: 3.4,
                            showTicks: false,
                            showDangerZone: false,
                            isLive: snap.sessionState.isLive,
                            sessionState: snap.sessionState,
                            logoColor: Color(hex: "#F5F6F8")
                        )
                        .frame(width: 44, height: 32)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(snap.id.displayName)
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(HubTheme.text)
                                    .lineLimit(1)

                                if isActiveApp {
                                    Text("Actif")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(Color(hex: "#22C55E"))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(Color(hex: "#22C55E").opacity(0.16))
                                        .clipShape(Capsule())
                                }
                            }

                            HStack(spacing: 6) {
                                Text(snap.source.label)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(snap.source.isOfficialLive ? Color(hex: "#22C55E") : HubTheme.secondary)
                                if let plan = snap.planName, !plan.isEmpty {
                                    Text("· \(plan)")
                                        .font(.system(size: 10))
                                        .foregroundColor(HubTheme.muted)
                                        .lineLimit(1)
                                }
                            }
                        }

                        Spacer(minLength: 4)

                        VStack(alignment: .trailing, spacing: 1) {
                            Text(snap.percentageLabel)
                                .font(.system(size: 15, weight: .bold).monospacedDigit())
                                .foregroundColor(active ? tint : HubTheme.muted)
                            Text(snap.dominantWindowLabel)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundColor(HubTheme.muted)
                        }
                    }

                    Text(snap.detailSubtitle)
                        .font(.system(size: 11))
                        .foregroundColor(HubTheme.secondary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        if let reset = snap.resetLabel {
                            Label(reset, systemImage: "arrow.clockwise")
                                .font(.system(size: 10))
                                .foregroundColor(HubTheme.muted)
                                .lineLimit(1)
                        } else {
                            Text(snap.sessionState.label)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(Color(hex: snap.sessionState.colorHex))
                        }

                        if let pace = snap.paceLabel {
                            Text("· \(pace)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(HubTheme.secondary)
                        }

                        Spacer(minLength: 0)

                        if snap.tokens24h > 0 {
                            Text("\(AICostPricing.formatTokens(snap.tokens24h)) · \(AICostPricing.formatUSD(snap.cost24hUSD))")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundColor(HubTheme.muted)
                        } else if !snap.installed {
                            Text("Non installé")
                                .font(.system(size: 10))
                                .foregroundColor(HubTheme.muted)
                        }
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isFocused ? tint.opacity(0.45) : .clear, lineWidth: 1)
                        .padding(-6)
                )
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Detailed Dual Window Card for Selected Provider

    private func focusedWindowsCard(for snap: AIProviderSnapshot) -> some View {
        let brand = Color(hex: snap.id.brandColorHex)

        return HubCard(padding: 18) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    AIProviderLogoView(
                        provider: snap.id,
                        size: 15,
                        color: brand
                    )
                    .frame(width: 30, height: 30)
                    .background(brand.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("\(snap.id.displayName) · Limites glissantes 5 h & 7 jours")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(HubTheme.text)
                            Text(snap.source.label)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(snap.source.isOfficialLive ? Color(hex: "#22C55E") : HubTheme.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.07))
                                .clipShape(Capsule())
                            if snap.didAutoDetectRecovery {
                                Text("Reprise détectée")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(Color(hex: "#22C55E"))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color(hex: "#22C55E").opacity(0.14))
                                    .clipShape(Capsule())
                            } else if snap.quotaErrorDetected {
                                Text("Quota atteint")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(Color(hex: "#EF4444"))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color(hex: "#EF4444").opacity(0.14))
                                    .clipShape(Capsule())
                            }
                        }

                        if snap.id == .claude {
                            Text(appState.planRelayInstalled
                                 ? "Hook StatusLine Claude Code actif · lecture directe en temps réel"
                                 : "Activez « StatusLine » dans Réglages > Agents pour un suivi 100 % exact depuis Claude Code")
                                .font(.system(size: 11))
                                .foregroundColor(HubTheme.secondary)
                        } else if snap.id == .antigravity {
                            Text("Compte suivi : \(snap.accountLabel) (\(snap.dominantWindowLabel))")
                                .font(.system(size: 11))
                                .foregroundColor(HubTheme.secondary)
                        } else {
                            Text(snap.detailSubtitle)
                                .font(.system(size: 11))
                                .foregroundColor(HubTheme.secondary)
                        }
                    }

                    Spacer()

                    if snap.id == .codex {
                        Button {
                            AppState.shared.refreshCodexPlanUsage()
                            Task { await usage.refreshNow() }
                        } label: {
                            Text("Lire Codex")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(HubButtonStyle())
                    }

                    Button {
                        Task { await usage.refreshNow() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(HubButtonStyle())
                    .help("Actualiser maintenant")

                    if snap.installed {
                        Button {
                            usage.focusApp(for: snap.id)
                        } label: {
                            Label("Ouvrir", systemImage: "arrow.up.forward.app")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(HubButtonStyle())
                    }
                }

                // Multi-account slot controls for Antigravity
                if snap.id == .antigravity && snap.source == .localLogs {
                    antigravityAccountToolbar
                }

                // Dual Rolling Window Speedometers
                if snap.id == .ollama {
                    HStack(spacing: 16) {
                        windowGaugePanel(
                            snap: snap,
                            title: "Charge VRAM / Modèles actifs",
                            fraction: snap.primaryFraction,
                            pctLabel: snap.percentageLabel,
                            detail: snap.localLoadedModels.isEmpty
                                ? "Aucun modèle chargé en mémoire"
                                : snap.localLoadedModels.joined(separator: ", "),
                            resetDate: nil,
                            isDominant: true
                        )
                    }
                } else {
                    HStack(spacing: 16) {
                        windowGaugePanel(
                            snap: snap,
                            title: "Fenêtre 5 heures",
                            fraction: snap.fiveHourFraction,
                            pctLabel: snap.fiveHourPercentageLabel,
                            detail: "\(snap.turns5h) tours · \(AICostPricing.formatTokens(snap.weightedTokens5h)) pondérés",
                            resetDate: snap.reset5hDate,
                            isDominant: snap.fiveHourFraction >= snap.sevenDayFraction
                        )

                        windowGaugePanel(
                            snap: snap,
                            title: "Semaine 7 jours",
                            fraction: snap.sevenDayFraction,
                            pctLabel: snap.sevenDayPercentageLabel,
                            detail: "\(snap.turns7d) tours · \(AICostPricing.formatTokens(snap.weightedTokens7d)) pondérés",
                            resetDate: snap.reset7dDate,
                            isDominant: snap.sevenDayFraction > snap.fiveHourFraction
                        )
                    }
                }
            }
        }
    }

    private var antigravityAccountToolbar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Compte Antigravity :")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(HubTheme.secondary)

                Picker("", selection: Binding(
                    get: { usage.activeAccountID },
                    set: { usage.switchAccount(to: $0) }
                )) {
                    ForEach(usage.accounts) { slot in
                        Text(slot.name).tag(slot.id)
                    }
                }
                .labelsHidden()
                .frame(width: 150)

                Button {
                    _ = usage.addNewAccountAndActivate()
                } label: {
                    Label("Nouveau compte", systemImage: "person.badge.plus")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(HubButtonStyle())

                Button {
                    usage.resetActiveAccountToZero()
                } label: {
                    Text("Repartir à 0 %")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(HubButtonStyle())

                if usage.activeAccount.latestIntervalStart != .distantPast {
                    Button {
                        usage.restoreFullHistoryForActiveAccount()
                    } label: {
                        Text("Tout inclure")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(HubButtonStyle())
                }

                if usage.accounts.count > 1 {
                    Button {
                        usage.deleteAccount(usage.activeAccountID)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 10.5))
                    }
                    .buttonStyle(HubButtonStyle())
                    .help("Supprimer ce profil")
                }

                Spacer(minLength: 0)
            }
            .padding(10)
            .background(Color.white.opacity(0.03))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text("Basculez ou réinitialisez ce profil si vous changez de compte Google dans Antigravity.")
                .font(.system(size: 10.5))
                .foregroundColor(HubTheme.muted)
        }
    }

    private func windowGaugePanel(
        snap: AIProviderSnapshot,
        title: String,
        fraction: Double,
        pctLabel: String,
        detail: String,
        resetDate: Date?,
        isDominant: Bool
    ) -> some View {
        let tint = Color(hex: AICostPricing.severityHex(for: fraction, active: snap.hasActivity || fraction > 0))
        let resetText = AICostPricing.formatCountdown(until: resetDate) ?? "En attente d’activité"

        return HStack(spacing: 14) {
            VStack(spacing: -2) {
                AISpeedometerGauge(
                    provider: snap.id,
                    fraction: fraction,
                    accentColor: tint,
                    lineWidth: 5.4,
                    showTicks: true,
                    showDangerZone: true,
                    isLive: snap.sessionState.isLive && isDominant,
                    sessionState: (snap.sessionState.isLive && isDominant) ? snap.sessionState : .idle,
                    logoColor: Color(hex: "#F5F6F8")
                )
                .frame(width: 82, height: 58)

                Text(pctLabel)
                    .font(.system(size: 14, weight: .bold).monospacedDigit())
                    .foregroundColor(HubTheme.text)
            }
            .frame(width: 88)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(HubTheme.text)
                    if isDominant {
                        Text("Prioritaire")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(tint.opacity(0.16))
                            .clipShape(Capsule())
                    }
                }

                Text(detail)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundColor(HubTheme.secondary)
                    .lineLimit(2)

                Label("Libération : \(resetText)", systemImage: "arrow.clockwise")
                    .font(.system(size: 10.5))
                    .foregroundColor(HubTheme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.white.opacity(isDominant ? 0.045 : 0.025))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isDominant ? tint.opacity(0.32) : Color.white.opacity(0.06), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Settings Card

    private var settingsCard: some View {
        HubCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Affichage Encoche & Détection automatique")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(HubTheme.text)

                HubRow(
                    title: "Encoche fermée (à droite de la caméra)",
                    detail: "Basculer automatiquement sur l’app IA active (Claude, Codex, Cursor, Antigravity, Gemini…)"
                ) {
                    Picker("", selection: $usage.compactDisplayMode) {
                        ForEach(CompactNotchUsageMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 260)
                }

                if usage.compactDisplayMode == .alwaysPrimary {
                    HubDivider()

                    HubRow(
                        title: "Assistant par défaut hors app IA",
                        detail: "Affiché dans l’encoche lorsque vous êtes sur une autre application"
                    ) {
                        Picker("", selection: $usage.selectedCompactProvider) {
                            Text("Automatique (plus actif)").tag(AIProviderID?.none)
                            ForEach(AIProviderID.allCases) { provider in
                                Text(provider.displayName).tag(AIProviderID?.some(provider))
                            }
                        }
                        .labelsHidden()
                        .frame(width: 220)
                    }
                }

                HubDivider()

                HubRow(
                    title: "Afficher le pourcentage sous le compteur",
                    detail: "Laisse uniquement le logo de l’IA et l’anneau de quota si désactivé"
                ) {
                    Toggle("", isOn: $usage.compactShowValue)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                HubDivider()

                HubRow(
                    title: "Alertes seuils 80 % et 100 %",
                    detail: "Journalise discrètement lorsqu’une fenêtre glissante sature"
                ) {
                    Toggle("", isOn: $usage.alertsEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                HubDivider()

                HubRow(
                    title: "Profil de marge conservatrice (Antigravity)",
                    detail: "Prend le pire des signaux entre tours modèle et tokens pondérés sur 5 h et 7 j"
                ) {
                    Picker("", selection: $usage.quotaProfile) {
                        ForEach(AntigravityQuotaProfile.allCases) { profile in
                            Text(profile.label).tag(profile)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }

                HubDivider()

                HubRow(
                    title: "Ajustement manuel fin Antigravity (5 h / 7 j)",
                    detail: "Décalez de ±30 % pour coller exactement au quota constaté"
                ) {
                    HStack(spacing: 12) {
                        Stepper("5 h : \(formatSigned(usage.fiveHourBiasPct))", value: $usage.fiveHourBiasPct, in: -30...30, step: 1)
                            .font(.system(size: 11.5).monospacedDigit())
                        Stepper("7 j : \(formatSigned(usage.sevenDayBiasPct))", value: $usage.sevenDayBiasPct, in: -30...30, step: 1)
                            .font(.system(size: 11.5).monospacedDigit())
                        if usage.fiveHourBiasPct != 0 || usage.sevenDayBiasPct != 0 {
                            Button("0 %") {
                                usage.resetBiasCalibration()
                            }
                            .buttonStyle(HubButtonStyle())
                        }
                    }
                }

                HubDivider()

                HubRow(
                    title: "Reprise automatique après changement de compte",
                    detail: "Réinitialise le compteur local Antigravity si une requête réussit après une saturation"
                ) {
                    Toggle("", isOn: $usage.autoResetOnQuotaRecovery)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        }
    }

    // MARK: - Model Cost Breakdown

    private var costBreakdownCard: some View {
        HubCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Consommation détaillée par modèle")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(HubTheme.text)
                        Text("Lecture locale en lecture seule (Claude, Codex, Antigravity, Gemini CLI)")
                            .font(.system(size: 12))
                            .foregroundColor(HubTheme.secondary)
                    }
                    Spacer()
                    Picker("Période", selection: $period) {
                        ForEach(CostPeriod.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }

                if periodStats.isEmpty {
                    HubEmptyState(
                        text: "Aucune consommation locale indexée sur cette période.",
                        color: "#38BDF8"
                    )
                } else {
                    ForEach(Array(periodStats.prefix(15).enumerated()), id: \.element.id) { idx, stat in
                        if idx > 0 { HubDivider() }
                        HStack(spacing: 12) {
                            AIProviderLogoView(
                                provider: stat.provider,
                                size: 13,
                                color: Color(hex: stat.provider.brandColorHex)
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(stat.model)
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    .foregroundColor(HubTheme.text)
                                Text("\(stat.provider.shortName) · \(stat.requests) tours · In \(AICostPricing.formatTokens(stat.inputTokens)) · Out \(AICostPricing.formatTokens(stat.outputTokens)) · Cache \(AICostPricing.formatTokens(stat.cacheTokens))")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(HubTheme.secondary)
                            }
                            Spacer()
                            Text(AICostPricing.formatUSD(stat.estimatedCostUSD))
                                .font(.system(size: 13, weight: .bold, design: .monospaced))
                                .foregroundColor(HubTheme.text)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }

    private func formatSigned(_ v: Int) -> String {
        v > 0 ? "+\(v)%" : "\(v)%"
    }
}
#endif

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
                    label: tr("App détectée"),
                    value: usage.activeAIProvider?.shortName ?? tr("En veille"),
                    note: usage.activeAIContextLabel.isEmpty ? tr("Détection automatique active") : usage.activeAIContextLabel
                )
                HubStatCard(
                    label: tr("Sessions actives"),
                    value: "\(activeLiveCount)",
                    note: "\(focusedSnap.id.displayName) · \(focusedSnap.percentageLabel)"
                )
                HubStatCard(
                    label: tr("Requêtes aujourd’hui"),
                    value: "\(totalRequestsToday)",
                    note: tr("Tous assistants détectés")
                )
                HubStatCard(
                    label: tr("Coût estimé (%1$@)", tr(period.rawValue)),
                    value: AICostPricing.formatUSD(totalCostInPeriod),
                    note: tr("%1$@ tokens réels", AICostPricing.formatTokens(totalTokensInPeriod))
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
                         ? AICostPricing.severityHex(for: snap.primaryFraction, active: snap.isQuotaKnown)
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
                                    Text(tr("Actif"))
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
                            Text(tr("Non installé"))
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
                            Text(tr("%1$@ · Limites glissantes 5 h & 7 jours", snap.id.displayName))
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
                                Text(tr("Reprise détectée"))
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(Color(hex: "#22C55E"))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color(hex: "#22C55E").opacity(0.14))
                                    .clipShape(Capsule())
                            } else if snap.quotaErrorDetected {
                                Text(tr("Quota atteint"))
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(Color(hex: "#EF4444"))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color(hex: "#EF4444").opacity(0.14))
                                    .clipShape(Capsule())
                            }
                        }

                        if snap.id == .claude {
                            Text(snap.quotaNote ?? snap.detailSubtitle)
                                .font(.system(size: 11))
                                .foregroundColor(HubTheme.secondary)
                        } else if snap.id == .antigravity {
                            Text(tr("Compte suivi : %1$@ (%2$@)", snap.accountLabel, snap.dominantWindowLabel))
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
                            Text(tr("Lire Codex"))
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
                    .help(tr("Actualiser maintenant"))

                    if snap.installed {
                        Button {
                            usage.focusApp(for: snap.id)
                        } label: {
                            Label(tr("Ouvrir"), systemImage: "arrow.up.forward.app")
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
                            title: tr("Charge VRAM / Modèles actifs"),
                            fraction: snap.knownFraction,
                            pctLabel: snap.percentageLabel,
                            detail: snap.localLoadedModels.isEmpty
                                ? tr("Aucun modèle chargé en mémoire")
                                : snap.localLoadedModels.joined(separator: ", "),
                            resetDate: nil,
                            isDominant: true
                        )
                    }
                } else if let cycle = snap.cycleFraction {
                    windowGaugePanel(
                        snap: snap,
                        title: tr("Ce mois-ci"),
                        fraction: cycle,
                        pctLabel: snap.percentageLabel,
                        detail: snap.detailSubtitle,
                        resetDate: snap.resetDate,
                        isDominant: true
                    )
                } else {
                    HStack(spacing: 16) {
                        windowGaugePanel(
                            snap: snap,
                            title: tr("Fenêtre 5 heures"),
                            fraction: snap.fiveHourFraction,
                            pctLabel: snap.fiveHourPercentageLabel,
                            detail: snap.fiveHourFraction == nil ? (snap.quotaNote ?? tr("Quota inconnu")) : tr("%1$@ tours", snap.turns5h),
                            resetDate: snap.reset5hDate,
                            isDominant: snap.isQuotaKnown && (snap.fiveHourFraction ?? -1) >= (snap.sevenDayFraction ?? -1)
                        )

                        windowGaugePanel(
                            snap: snap,
                            title: tr("Semaine 7 jours"),
                            fraction: snap.sevenDayFraction,
                            pctLabel: snap.sevenDayPercentageLabel,
                            detail: snap.sevenDayFraction == nil ? (snap.quotaNote ?? tr("Quota inconnu")) : tr("%1$@ tours", snap.turns7d),
                            resetDate: snap.reset7dDate,
                            isDominant: (snap.sevenDayFraction ?? -1) > (snap.fiveHourFraction ?? -1)
                        )
                    }
                }
            }
        }
    }

    private var antigravityAccountToolbar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(tr("Compte Antigravity :"))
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
                    Label(tr("Nouveau compte"), systemImage: "person.badge.plus")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(HubButtonStyle())

                Button {
                    usage.resetActiveAccountToZero()
                } label: {
                    Text(tr("Remettre à zéro"))
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(HubButtonStyle())

                if usage.activeAccount.latestIntervalStart != .distantPast {
                    Button {
                        usage.restoreFullHistoryForActiveAccount()
                    } label: {
                        Text(tr("Tout inclure"))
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
                    .help(tr("Supprimer ce profil"))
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

            Text(tr("Basculez ou réinitialisez ce profil si vous changez de compte Google dans Antigravity."))
                .font(.system(size: 10.5))
                .foregroundColor(HubTheme.muted)
        }
    }

    private func windowGaugePanel(
        snap: AIProviderSnapshot,
        title: String,
        fraction: Double?,
        pctLabel: String,
        detail: String,
        resetDate: Date?,
        isDominant: Bool
    ) -> some View {
        let tint = Color(hex: AICostPricing.severityHex(for: fraction ?? 0, active: fraction != nil))
        let resetText = AICostPricing.formatCountdown(until: resetDate) ?? "inconnue"

        return HStack(spacing: 14) {
            VStack(spacing: -2) {
                AISpeedometerGauge(
                    provider: snap.id,
                    fraction: fraction ?? 0,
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
                        Text(tr("Prioritaire"))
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

                Label(tr("Libération : %1$@", resetText), systemImage: "arrow.clockwise")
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

    private var shownAIs: [AIProviderID] { usage.orderedHubSnapshots.filter { $0.installed || $0.hasActivity }.map(\.id) }

    private var settingsCard: some View {
        HubCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                Text(tr("Affichage Encoche & Détection automatique"))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(HubTheme.text)

                HubRow(
                    title: tr("Encoche fermée (à droite de la caméra)"),
                    detail: tr("Basculer automatiquement sur l’app IA active (Claude, Codex, Cursor, Antigravity, Gemini…)")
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
                        title: tr("Assistant par défaut hors app IA"),
                        detail: tr("Affiché dans l’encoche lorsque vous êtes sur une autre application")
                    ) {
                        Picker("", selection: $usage.selectedCompactProvider) {
                            Text(tr("Automatique (plus actif)")).tag(AIProviderID?.none)
                            ForEach(AIProviderID.allCases) { provider in
                                Text(provider.displayName).tag(AIProviderID?.some(provider))
                            }
                        }
                        .labelsHidden()
                        .frame(width: 220)
                    }
                }

                HubDivider()

                HubRow(title: tr("IA à afficher dans l’encoche")) {
                    Menu(tr("%1$@ sur %2$@", shownAIs.filter(usage.isProviderVisible).count, shownAIs.count)) {
                        ForEach(shownAIs) { provider in
                            Toggle(provider.displayName, isOn: Binding(get: { usage.isProviderVisible(provider) },
                                                                       set: { _ in usage.toggleProviderVisibility(provider) }))
                        }
                    }
                    .frame(width: 120)
                }

                HubDivider()

                HubRow(
                    title: tr("Afficher le pourcentage sous le compteur"),
                    detail: tr("Laisse uniquement le logo de l’IA et l’anneau de quota si désactivé")
                ) {
                    Toggle("", isOn: $usage.compactShowValue)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                HubDivider()

                HubRow(
                    title: tr("Alertes seuils 80 % et 100 %"),
                    detail: tr("Journalise discrètement lorsqu’une fenêtre glissante sature")
                ) {
                    Toggle("", isOn: $usage.alertsEnabled)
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
                        Text(tr("Consommation détaillée par modèle"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(HubTheme.text)
                        Text(tr("Lecture locale en lecture seule (Claude, Codex, Antigravity, Gemini CLI)"))
                            .font(.system(size: 12))
                            .foregroundColor(HubTheme.secondary)
                    }
                    Spacer()
                    Picker(tr("Période"), selection: $period) {
                        ForEach(CostPeriod.allCases) { p in
                            Text(tr(p.rawValue)).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }

                if periodStats.isEmpty {
                    HubEmptyState(
                        text: tr("Aucune consommation locale indexée sur cette période."),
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
                                Text("\(stat.provider.shortName) · \(stat.requests) \(tr("tours")) · In \(AICostPricing.formatTokens(stat.inputTokens)) · Out \(AICostPricing.formatTokens(stat.outputTokens)) · Cache \(AICostPricing.formatTokens(stat.cacheTokens))")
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

}
#endif

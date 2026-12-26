import SwiftUI

/// The notch opened on an announcement (an AI finished, its usage started again…): a ring draws itself
/// around the AI's logo, the sign bounces in, the words slide in, and a thin line runs out until it folds.
struct AnnounceCardView: View {
    @ObservedObject private var alerts = AgentAlerts.shared
    @State private var drawn = false
    @State private var shown = false
    @State private var left: CGFloat = 1

    var body: some View {
        Group {
            if let a = alerts.announcement {
                content(a)
                    .id(a.id)
                    .onAppear { play() }
                    .onChange(of: a.id) { play() }
            } else {
                Color.clear
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { alerts.openAnnouncement() }
    }

    private func content(_ a: AgentAlerts.Announcement) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.10), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: drawn ? 1 : 0)
                        .stroke(Color(hex: "#F5F6F8"), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if let provider = a.provider {
                        AIProviderLogoView(provider: provider, size: 24)
                            .scaleEffect(shown ? 1 : 0.4)
                            .opacity(shown ? 1 : 0)
                    }
                    Image(systemName: a.icon)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .background(Circle().fill(Color.black).padding(-2))
                        .offset(x: 17, y: 15)
                        .symbolEffect(.bounce, value: shown)
                        .scaleEffect(shown ? 1 : 0.2)
                }
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 3) {
                    Text(a.title)
                        .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                        .foregroundColor(Color(hex: "#F5F6F8"))
                        .lineLimit(1)
                    if !a.detail.isEmpty {
                        Text(a.detail)
                            .font(.system(size: 12))
                            .foregroundColor(Color.white.opacity(0.6))
                            .lineLimit(1)
                    }
                }
                .offset(x: shown ? 0 : -14)
                .opacity(shown ? 1 : 0)

                Spacer(minLength: 8)
                MarkMochiAvatar(size: 30, smile: true)
                    .scaleEffect(shown ? 1 : 0.6)
                    .opacity(shown ? 1 : 0)
            }
            .padding(.horizontal, 26)
            Spacer(minLength: 0)
            GeometryReader { geo in
                Capsule().fill(Color.white.opacity(0.35))
                    .frame(width: geo.size.width * left, height: 2)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(height: 2)
            .padding(.horizontal, 40)
            .padding(.bottom, 10)
        }
    }

    private func play() {
        drawn = false; shown = false; left = 1
        withAnimation(.easeOut(duration: 0.7).delay(0.15)) { drawn = true }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.68).delay(0.3)) { shown = true }
        withAnimation(.linear(duration: AgentAlerts.announceSeconds - 0.3).delay(0.3)) { left = 0 }
    }
}

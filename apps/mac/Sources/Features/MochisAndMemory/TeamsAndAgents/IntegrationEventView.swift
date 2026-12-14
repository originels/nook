import SwiftUI

struct IntegrationEventView: View {
    @ObservedObject var state: AppState

    var body: some View {
        ZStack {
            CardBackground(wash: .indigo)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color(hex: state.integrationEventColor))
                        .frame(width: 14, height: 14)
                        .overlay(
                            Image(systemName: state.integrationEventIcon)
                                .font(.system(size: 8))
                                .foregroundColor(.white)
                        )
                    
                    Text("Terminal")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(.primary)
                    
                    Text("executed command")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundColor(.secondary)
                    
                    Spacer()
                }
                .padding(.bottom, 2)
                
                CodeBlock(text: state.integrationEventMessage.replacingOccurrences(of: "Terminal: ", with: "").replacingOccurrences(of: "Exécution auto: ", with: ""))
            }
            .padding(.horizontal, 24)
            .padding(.top, 14) // Adjust to fit height: 100
        }
    }
}

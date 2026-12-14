#if !APPSTORE
import SwiftUI

struct FaceUnlockSettingsView: View {
    @ObservedObject private var face = FaceUnlockManager.shared
    @State private var password = ""

    var body: some View {
        GroupBox(tr("Face ID (caméra)")) {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("Moins sûr que Touch ID : la caméra n’a pas de capteur de profondeur, une vidéo de toi peut la tromper. Tes mots de passe KeePass restent protégés par Touch ID."))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !FaceEngine.isModelInstalled {
                    Text(tr("Modèle de reconnaissance absent. Place ArcFace.mlpackage dans ~/Library/Application Support/Nook/models/."))
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                        .textSelection(.enabled)
                } else {
                    HStack {
                        Button(face.isEnrolled ? tr("Ré-enregistrer mon visage") : tr("Enregistrer mon visage")) { face.enroll() }
                            .buttonStyle(.borderedProminent)
                        if face.isEnrolled {
                            Button(tr("Tester")) { face.verify { _ in } }
                            Button(tr("Effacer")) { face.erase() }
                        }
                    }
                    .disabled(face.isBusy)

                    if face.isEnrolled {
                        HStack {
                            Text(tr("Exigence"))
                            Slider(value: $face.threshold, in: 0.45...0.7)
                            Text(String(format: "%.2f", face.threshold)).monospacedDigit()
                        }
                        Divider()
                        Toggle(tr("Déverrouiller l’écran du Mac au réveil"), isOn: $face.unlockScreen)
                            .disabled(!face.hasPassword)
                        Text(tr("Nook garde ton mot de passe dans le trousseau et le tape sur l’écran verrouillé. Il faut l’autorisation Accessibilité."))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            SecureField(face.hasPassword ? tr("Mot de passe enregistré") : tr("Mot de passe du Mac"), text: $password)
                            Button(tr("Enregistrer")) {
                                face.setPassword(password)
                                password = ""
                            }
                            .disabled(password.isEmpty)
                        }
                    }
                }

                if !face.message.isEmpty {
                    Text(face.message).font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
            .padding(6)
        }
    }
}
#endif

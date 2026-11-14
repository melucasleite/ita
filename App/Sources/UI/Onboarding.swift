import SwiftUI

struct AuthView: View {
    @Environment(AppModel.self) private var model
    @State private var email = ""
    @State private var password = ""
    @State private var creating = false
    @State private var working = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                MikaView(look: .init())
                    .frame(height: 150)
                    .padding(.top, 40)
                Text("Ita").font(.pixel(34, bold: true))
                Text("Happy wife, happy farm.").foregroundStyle(Palette.inkSoft)

                VStack(spacing: 12) {
                    PixelField(title: "Email", text: $email)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                    PixelField(title: "Password", text: $password, secure: true)
                        .textContentType(creating ? .newPassword : .password)
                    Button(creating ? "Create account" : "Sign in") {
                        Task {
                            working = true
                            if creating {
                                await model.signUp(email: email, password: password)
                            } else {
                                await model.signIn(email: email, password: password)
                            }
                            working = false
                        }
                    }
                    .buttonStyle(PixelButtonStyle())
                    .disabled(working || email.isEmpty || password.count < 6)
                }
                .pixelPanel()

                Button(creating ? "I already have an account" : "First time? Create an account") {
                    creating.toggle()
                }
                .font(.pixel(16))
            }
            .padding(20)
            .readableColumn()
        }
        .farmPage()
    }
}

/// After signing in for the first time: start a farm, or join your partner's.
struct PairingView: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var joining = false
    @State private var farmName = "Our Farm"
    @State private var role: Role = .caretaker
    @State private var code = ""
    @State private var working = false

    private var ready: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (joining ? code.count >= 6 : !farmName.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("Welcome!").font(.pixel(30, bold: true)).padding(.top, 30)
                Text("Two phones share one farm. One of you starts it, the other joins with a code.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Palette.inkSoft)

                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("Your name")
                    PixelField(title: "What should Ita call you?", text: $name)
                }
                .pixelPanel()

                Picker("", selection: $joining) {
                    Text("Start a farm").tag(false)
                    Text("Join with a code").tag(true)
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 10) {
                    if joining {
                        SectionTitle("Invite code")
                        PixelField(title: "8 letters and numbers", text: $code)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                        Text("You'll find it on your partner's Diary tab.")
                            .font(.pixel(14)).foregroundStyle(Palette.inkSoft)
                    } else {
                        SectionTitle("Farm name")
                        PixelField(title: "Our Farm", text: $farmName)
                        SectionTitle("Your part")
                        ForEach(Role.allCases, id: \.self) { option in
                            Button {
                                role = option
                            } label: {
                                HStack {
                                    Image(systemName: role == option ? "largecircle.fill.circle" : "circle")
                                    VStack(alignment: .leading) {
                                        Text(option.title).font(.pixel(18, bold: true))
                                        Text(option.blurb).font(.pixel(14)).foregroundStyle(Palette.inkSoft)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .pixelPanel()

                Button(joining ? "Join the farm" : "Start the farm") {
                    Task {
                        working = true
                        if joining {
                            await model.joinHousehold(code: code, displayName: name)
                        } else {
                            await model.createHousehold(name: farmName, displayName: name, role: role)
                        }
                        working = false
                    }
                }
                .buttonStyle(PixelButtonStyle())
                .disabled(!ready || working)

                Button("Sign out") { Task { await model.signOut() } }
                    .font(.pixel(15))
            }
            .padding(20)
            .readableColumn()
        }
        .farmPage()
    }
}

import SwiftUI

/// 關於你：全部選填，改了自動存。只用來挑跟使用者有關的古書條文
struct ProfileView: View {
    @State private var profile = Storage.shared.load(Profile.self, from: .profile) ?? Profile()
    @State private var pickingBirthday = false
    @State private var draft = Date()
    @State private var birthdayError: String?
    @State private var confirmClear = false

    var body: some View {
        Page {
            PageTitle(
                title: "關於你", lead: "想填再填，改了會自己存。這些只用來找跟你有關的古書，不會說成是從臉上看出來的。",
                pushed: true)
            Card {
                CardBlock(divider: false) {
                    Text("怎麼稱呼").font(.headline)
                    field("例如 小美", $profile.name, limit: Prompt.Limits.short)
                    Note("為什麼問：回答的時候可以叫你的名字，別的地方不會用。")
                }
                CardBlock { birthday }
                CardBlock {
                    single("性別", ["男", "女"], $profile.gender, "為什麼問：古書算每一年走到哪裡，男生從左邊算，女生從右邊算。講到結婚，男生女生的說法也不一樣。")
                }
            }

            // 「家人和感情」三欄拿掉（多米 11/28）：填了會被 AI 講回來，聽起來像從臉上看出來的。
            // 舊版填過的看不到也改不了，不再送出去、不算填了幾欄（Profile.forAsk）

            SectionTitle("工作")
            Card {
                CardBlock(divider: false) {
                    single(
                        "你現在在做什麼", ["上班族", "自己創業或接案", "學生", "家管", "退休", "待業", "其他"], $profile.work,
                        "為什麼問：古書講到工作，要照你的情況說才聽得懂。")
                }
                CardBlock {
                    Text("做什麼工作").font(.headline)
                    field("例如 開餐廳、寫程式", $profile.field, limit: Prompt.Limits.short)
                    Note("為什麼問：你問工作的時候，可以用你熟悉的事來說明。")
                }
            }

            SectionTitle("臉和回答")
            Card {
                CardBlock(divider: false) {
                    multiple(
                        "臉上動過，或最近變了的地方", ["牙齒矯正", "嘴唇動過", "明顯疤痕"], $profile.faceChanges,
                        "為什麼問：這附近可能會量得不準，回答的時候會提醒你。眉毛和鼻子，掃描前已經問過了。")
                }
                CardBlock {
                    Text("回答要短一點嗎").font(.headline)
                    Picker("回答要短一點嗎", selection: $profile.answerLength) {
                        Text("一般").tag("")
                        Text("短").tag("短")
                    }
                    .pickerStyle(.segmented)
                    Note("短的最多 100 個字，一般最多 250 個字。")
                }
            }

            Note("這個 app 只看臉，所以不問你幾點出生、名字幾畫、血型和星座。你填的只存在這支手機。問古書的時候，才會用文字傳出去；生日不傳，只傳年紀。")
                .padding(.horizontal, Theme.tight)
            if !profile.isEmpty {
                Button("清掉自我介紹") { confirmClear = true }.buttonStyle(.ghost)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: profile) { _, value in save(value) }
        .alert("要清掉自我介紹嗎？", isPresented: $confirmClear) {
            Button("清掉", role: .destructive) {
                profile = Profile()
                pickingBirthday = false
                birthdayError = nil
            }
            Button("先不用", role: .cancel) {}
        } message: {
            Text("這一頁填的會全部清掉，找不回來。報告和問過的問題還在。")
        }
    }

    private func save(_ value: Profile) {
        if value.isEmpty {
            Storage.shared.remove(.profile)
        } else {
            Storage.shared.save(value, to: .profile)
        }
    }

    // MARK: 生日

    @ViewBuilder private var birthday: some View {
        Text("生日").font(.headline)
        if pickingBirthday {
            DatePicker("生日", selection: $draft, in: range, displayedComponents: .date)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .environment(\.calendar, Birthday.gregorian)
                .frame(maxWidth: .infinity)
                .frame(height: Theme.wheelHeight)
                .clipped()
            Button("就是這一天", action: keepBirthday).buttonStyle(.ghost)
            Button("取消") { pickingBirthday = false }.buttonStyle(.textOnly)
        } else if let b = profile.birthday {
            Text("\(String(b.year)) 年 \(b.month) 月 \(b.day) 日" + ageText)
            HStack(spacing: Theme.section) {
                Button("修改") { openBirthday(b.date) }
                Button("拿掉", role: .destructive) { profile.birthday = nil }
            }
            .buttonStyle(.borderless)
            .frame(minHeight: Theme.touch)
        } else {
            if let age = profile.age { Text("你之前填 \(age) 歲。填了生日，每年會自己加一歲。") }
            Button("填生日") { openBirthday(nil) }.buttonStyle(.ghost)
            if profile.age != nil {
                Button("拿掉之前填的年紀") { profile.age = nil }.buttonStyle(.textOnly)
            }
        }
        if let birthdayError { Note(birthdayError, warn: true) }
        Note("為什麼問：古書說每一歲看臉上一個地方，所以要知道你今年幾歲。還沒滿 18 歲不能用。")
    }

    private var ageText: String {
        profile.currentAge().map { "・\($0) 歲" } ?? ""
    }

    private var range: ClosedRange<Date> {
        let calendar = Birthday.gregorian
        let now = Date()
        let latest = calendar.date(byAdding: .year, value: -Profile.ages.lowerBound, to: now) ?? now
        let earliest = calendar.date(byAdding: .year, value: -Profile.ages.upperBound, to: now) ?? latest
        return min(earliest, latest)...latest
    }

    private func openBirthday(_ date: Date?) {
        let start = Birthday(year: 1995, month: 1, day: 1).date ?? range.upperBound
        draft = min(max(date ?? start, range.lowerBound), range.upperBound)
        birthdayError = nil
        pickingBirthday = true
    }

    private func keepBirthday() {
        let picked = Birthday(draft)
        guard picked.isAccepted(on: Date()) else {
            birthdayError = "滿 18 歲才能用這個 app，所以這個生日沒有存。"
            return
        }
        profile.birthday = picked
        profile.age = nil
        birthdayError = nil
        pickingBirthday = false
    }

    // MARK: 欄位

    private func field(
        _ prompt: String, _ text: Binding<String>, limit: Int, lines: ClosedRange<Int> = 1...2
    ) -> some View {
        TextField(prompt, text: text, axis: .vertical)
            .lineLimit(lines)
            .padding(Theme.rowPadV)
            .background(Theme.fill)
            .clipShape(RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
            .onChange(of: text.wrappedValue) { _, value in
                // 只按了換行或空白：當成沒填，提示字才會回來
                if !value.isEmpty, value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    text.wrappedValue = ""
                    return
                }
                let clipped = Prompt.clip(value, limit)
                if clipped != value { text.wrappedValue = clipped }
            }
    }

    private func single(_ title: String, _ options: [String], _ value: Binding<String>, _ why: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.item) {
            Text(title).font(.headline)
            Picker(title, selection: value) {
                Text("不想說").tag("")
                ForEach(options, id: \.self) { Text($0).tag($0) }
                // 舊版存過、現在沒有的選項，留著不動
                if !value.wrappedValue.isEmpty, !options.contains(value.wrappedValue) {
                    Text(value.wrappedValue).tag(value.wrappedValue)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(minHeight: Theme.touch)
            Note(why)
        }
    }

    private func multiple(_ title: String, _ options: [String], _ value: Binding<[String]>, _ why: String)
        -> some View
    {
        VStack(alignment: .leading, spacing: Theme.item) {
            Text(title).font(.headline)
            FlowLayout(spacing: Theme.item) {
                ForEach(options, id: \.self) { option in
                    let on = value.wrappedValue.contains(option)
                    Button {
                        toggle(option, value, options)
                    } label: {
                        Text(option)
                            .font(.subheadline.weight(on ? .semibold : .regular))
                            .foregroundStyle(on ? Theme.onAccent : Color.primary)
                            .padding(.horizontal, Theme.cardPad)
                            .frame(minHeight: Theme.touch)
                            .background(on ? Theme.accent : Theme.fill)
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Note(why)
        }
    }

    /// 「沒有特別的」跟其他選項不會同時選到
    private func toggle(_ option: String, _ value: Binding<[String]>, _ options: [String]) {
        let none = "沒有特別的"
        var picked = value.wrappedValue
        if let i = picked.firstIndex(of: option) {
            picked.remove(at: i)
        } else if option == none {
            picked = [none]
        } else {
            picked.removeAll { $0 == none }
            picked.append(option)
        }
        value.wrappedValue = options.filter { picked.contains($0) }
    }
}

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Form {
            Section("外部编辑器") {
                TextField("应用名称",
                          text: $settings.settings.editorCommand,
                          prompt: Text("例如：Typora、Visual Studio Code"))
                Text("留空时使用内置纯文本编辑器。填写应用名称后，点「编辑」将用该应用打开源文件。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("默认主题") {
                Picker("默认主题", selection: $settings.settings.themePref) {
                    Text("跟随系统").tag(ThemePref.system)
                    Text("浅色").tag(ThemePref.light)
                    Text("深色").tag(ThemePref.dark)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Text("未单独切换主题的文档使用此设置；已单独切换的文档保留各自选择。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 260)
    }
}

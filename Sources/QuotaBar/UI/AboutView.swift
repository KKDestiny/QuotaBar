import AppKit
import SwiftUI

/// 「关于」页面：应用名称、版本、开发者、个人网站、支持供应商与 MIT 协议。
struct AboutView: View {
    static let size = CGSize(width: 420, height: 410)

    let version: String

    private static let developer = "林晓州"
    private static let websiteURL = URL(string: "https://linxiaozhou.com")!
    private static let repoURL = URL(string: "https://github.com/KKDestiny/QuotaBar")!

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().padding(.horizontal, 24)
            VStack(spacing: 10) {
                row(label: "开发者") {
                    Text(Self.developer)
                        .font(.system(size: 12, weight: .semibold))
                        .textSelection(.enabled)
                }
                row(label: "个人网站") {
                    link("https://linxiaozhou.com", to: Self.websiteURL)
                }
                row(label: "开源仓库") {
                    link("https://github.com/KKDestiny/QuotaBar", to: Self.repoURL)
                }
                row(label: "支持供应商") {
                    Text("DeepSeek · MiniMax · 智谱 · OpenCode")
                        .font(.system(size: 12, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 15)
            Divider().padding(.horizontal, 24)
            footer
            Spacer(minLength: 0)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 76, height: 76)
            Text("QuotaBar")
                .font(.system(size: 21, weight: .bold))
            Text("版本 \(version)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.top, 24)
        .padding(.bottom, 16)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                label("开源协议")
                Text("MIT License")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
            }
            Text("Copyright (c) 2026 \(Self.developer)。按 MIT 协议开源，可自由使用、修改与分发。")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider().padding(.vertical, 1)
            row(label: "数据存储") {
                Text("~/Library/Application Support/QuotaBar")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 14)
        .padding(.bottom, 16)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 64, alignment: .leading)
    }

    private func row<Content: View>(label text: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            label(text)
            content()
            Spacer(minLength: 0)
        }
    }

    private func link(_ text: String, to url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 4) {
                Text(text)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 10, weight: .semibold))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
        .help(url.absoluteString)
    }
}

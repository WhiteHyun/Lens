import ButtonsUI
import DesignTokens
import ModelCodeKit
import SwiftUI
import SyntaxHighlightUI
import TooltipUI

public struct ModelCodePane: View {
  let json: String
  let schema: ModelSchema?
  let onClose: () -> Void

  @AppStorage("modelCodeLanguage") private var language: ModelCodeLanguage = .swift
  @State private var code: ModelCode?
  @State private var codeText: AttributedString = .init()
  @State private var reading: ReadingKind?
  @State private var readJSON: String?
  @State private var isReadFromSpec = false

  private enum ReadingKind {
    case model
    case invalidJSON
    case noShape
  }

  public init(json: String, schema: ModelSchema? = nil, onClose: @escaping () -> Void) {
    self.json = json
    self.schema = schema
    self.onClose = onClose
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      Divider()
      if let code, reading != .noShape {
        origin
        if reading == .invalidJSON {
          staleNotice
        } else {
          if code.missingRequiredCount > 0 {
            missingRequiredNotice(count: code.missingRequiredCount)
          }
          if code.unknownTypeCount > 0 {
            unknownTypesNotice(count: code.unknownTypeCount)
          }
          if !code.unlistedValues.isEmpty {
            unlistedValuesNotice(code.unlistedValues)
          }
        }
        ScrollView([.vertical, .horizontal]) {
          Text(codeText)
            .font(.appMonoSmall)
            .textSelection(.enabled)
            .fixedSize()
            .padding(AppLayout.Padding.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .accessibilityIdentifier("modelCode")
      } else if let reading {
        noModel(isInvalid: reading == .invalidJSON)
      } else {
        Color.clear
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .task(id: Source(json: json, schema: schema, language: language)) {
      if reading != nil, readJSON != json {
        try? await Task.sleep(for: .milliseconds(150))
      }
      guard !Task.isCancelled else { return }
      let read = await Self.read(json, schema: schema, language: language)
      guard !Task.isCancelled else { return }
      switch read {
      case let .model(model):
        code = model
        codeText = Self.attributed(model, language: language)
        reading = .model

      case .invalidJSON:
        if code != nil, codeLanguage != language {
          code = nil
        }
        reading = .invalidJSON

      case .noShape:
        code = nil
        reading = .noShape
      }
      codeLanguage = language
      readJSON = json
      isReadFromSpec = schema != nil
    }
    .onChange(of: CodeColorSettings.shared.revision) {
      if let code, let codeLanguage {
        codeText = Self.attributed(code, language: codeLanguage)
      }
    }
  }

  @State private var codeLanguage: ModelCodeLanguage?

  private struct Source: Equatable {
    let json: String
    let schema: ModelSchema?
    let language: ModelCodeLanguage
  }

  @concurrent
  private static func read(
    _ json: String,
    schema: ModelSchema?,
    language: ModelCodeLanguage,
  ) async -> ModelCodeGenerator.Reading {
    ModelCodeGenerator.read(json, schema: schema, language: language)
  }

  private var header: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Text("Model")
        .font(.appHeadline)

      Picker("Model language", selection: $language) {
        Text(verbatim: "Swift").tag(ModelCodeLanguage.swift)
        Text(verbatim: "Kotlin").tag(ModelCodeLanguage.kotlin)
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .controlSize(.small)
      .fixedSize()
      .accessibilityIdentifier("modelLanguage")

      Spacer(minLength: 0)

      CopyButton("Copy") { code?.text }
        .buttonStyle(.lensQuiet)
        .id(language)
        .disabled(code == nil || reading == .noShape)
        .lensTooltip("Copy the model")
        .accessibilityIdentifier("modelCopy")

      Button(action: onClose) {
        Image(systemName: "xmark")
          .frame(width: 18)
      }
      .buttonStyle(.lensQuiet)
      .lensTooltip("Close")
      .accessibilityLabel("Close")
      .accessibilityIdentifier("modelClose")
    }
    .padding(.horizontal, AppLayout.Padding.md)
    .frame(height: 44)
  }

  private var origin: some View {
    Text(isReadFromSpec ? "Types and descriptions from the API spec" : "Read from this body")
      .font(.appCaption)
      .foregroundStyle(.secondary)
      .lensTooltip(
        isReadFromSpec
          ? "The spec this rule was imported from decides the types. The body gives the sample values."
          : "The types are what this one body shows. A rule imported from an API spec takes them from the spec."
      )
      .padding(.horizontal, AppLayout.Padding.md)
      .padding(.vertical, AppLayout.Padding.sm)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityIdentifier("modelOrigin")
  }

  private func missingRequiredNotice(count: Int) -> some View {
    notice(
      Text("Required by the spec, not in this body: \(count)"),
      tooltip: "A client that decodes this body as the model fails on these keys. Add them to the body, or check the spec.",
      identifier: "modelMissingRequired",
    )
  }

  private func unknownTypesNotice(count: Int) -> some View {
    notice(
      Text("Types the sample doesn't show: \(count)"),
      tooltip: "A null, an empty array, or values of different types under one key. Fill these in by hand.",
      identifier: "modelUnknownTypes",
    )
  }

  private func unlistedValuesNotice(_ values: [String]) -> some View {
    notice(
      values.count == 1
        ? Text("The body has \"\(values[0])\", which the spec doesn't list")
        : Text("Values the spec doesn't list: \(values.count)"),
      tooltip: "A client that decodes this body as the model fails on these values. Check the body, or the spec's list.",
      identifier: "modelUnlistedValues",
    )
  }

  private var staleNotice: some View {
    notice(
      Text("The body isn't valid JSON now"),
      tooltip: "This is the model of the last body that was. It follows again once the JSON is valid.",
      identifier: "modelStale",
    )
  }

  private func notice(_ text: Text, tooltip: LocalizedStringResource, identifier: String) -> some View {
    Label { text } icon: { Image(systemName: "exclamationmark.triangle.fill") }
      .font(.appCaption)
      .foregroundStyle(Color.lensTextWarning)
      .lensTooltip(tooltip)
      .padding(.horizontal, AppLayout.Padding.md)
      .padding(.vertical, AppLayout.Padding.sm)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.lensFillWarningWeak)
      .accessibilityIdentifier(identifier)
  }

  private func noModel(isInvalid: Bool) -> some View {
    VStack(spacing: AppLayout.Padding.xs) {
      Text("No Model for This Body")
        .font(.appBody.weight(.semibold))
      Text(isInvalid ? "The body isn't valid JSON." : "A model is read from a JSON object or array.")
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
    .padding(AppLayout.Padding.md)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityIdentifier("modelEmpty")
  }

  static func attributed(_ code: ModelCode, language: ModelCodeLanguage) -> AttributedString {
    let syntax: CodeSyntaxLanguage = language == .swift ? .swift : .kotlin
    var text = AttributedString()
    for (index, line) in code.lines.enumerated() {
      if line.isMarked {
        var declaration = AttributedString(line.text)
        declaration.foregroundColor = Color.lensTextWarning
        declaration.backgroundColor = Color.lensFillWarningWeak
        text.append(declaration)
      } else {
        text.append(CodeSyntaxHighlighter.attributed(line.text, language: syntax))
      }
      if index < code.lines.count - 1 {
        text.append(AttributedString("\n"))
      }
    }
    return text
  }
}

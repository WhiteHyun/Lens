import Foundation

public enum ModelCodeLanguage: String, CaseIterable, Sendable, Identifiable {
  case swift
  case kotlin

  public var id: String {
    rawValue
  }
}

public struct ModelCode: Equatable, Sendable {
  public struct Line: Equatable, Sendable {
    public var text: String
    public var hasUnknownType: Bool
    public var isMissingRequired: Bool
    public var unlistedValues: [String]

    public init(
      text: String,
      hasUnknownType: Bool = false,
      isMissingRequired: Bool = false,
      unlistedValues: [String] = [],
    ) {
      self.text = text
      self.hasUnknownType = hasUnknownType
      self.isMissingRequired = isMissingRequired
      self.unlistedValues = unlistedValues
    }

    public var isMarked: Bool {
      hasUnknownType || isMissingRequired || !unlistedValues.isEmpty
    }
  }

  public var lines: [Line]

  public init(lines: [Line]) {
    self.lines = lines
  }

  public var text: String {
    lines.map(\.text).joined(separator: "\n")
  }

  public var unknownTypeCount: Int {
    lines.count(where: \.hasUnknownType)
  }

  public var missingRequiredCount: Int {
    lines.count(where: \.isMissingRequired)
  }

  public var unlistedValues: [String] {
    var seen = Set<String>()
    return lines.flatMap(\.unlistedValues).filter { seen.insert($0).inserted }
  }
}

public enum ModelCodeGenerator {
  public enum Reading: Equatable, Sendable {
    case model(ModelCode)
    case invalidJSON
    case noShape
  }

  public static func generate(
    from json: String,
    schema: ModelSchema? = nil,
    language: ModelCodeLanguage,
    rootName: String = "Response",
  ) -> ModelCode? {
    guard case let .model(code) = read(json, schema: schema, language: language, rootName: rootName) else {
      return nil
    }
    return code
  }

  public static func read(
    _ json: String,
    schema: ModelSchema? = nil,
    language: ModelCodeLanguage,
    rootName: String = "Response",
  ) -> Reading {
    guard let value = OrderedJSON.parse(json) else { return .invalidJSON }
    let root: Inferred
    var rootName = rootName
    if let schema, schema.kind == .object || schema.kind == .array {
      root = combine(schema, samples: [value], isInBody: true)
      if schema.kind == .object, let name = schema.name {
        rootName = Naming.typeName(from: name)
      }
    } else {
      root = infer(value)
    }
    switch root.shape {
    case .object, .array:
      break

    default:
      return .noShape
    }
    var writer = ModelWriter(language: language)
    return .model(writer.write(root, rootName: rootName))
  }
}

private indirect enum Shape {
  case unknown(Unknown)
  case bool
  case int(wide: Bool)
  case double
  case string(isDate: Bool)
  case enumeration(EnumShape)
  case array(Inferred)
  case object(ObjectShape)

  enum Unknown {
    case null
    case emptyArray
    case mixed
    case anyInSpec

    var note: String {
      switch self {
      case .null: "null in the sample"
      case .emptyArray: "empty in the sample"
      case .mixed: "values of different types in the sample"
      case .anyInSpec: "any value in the spec"
      }
    }
  }
}

private struct Inferred {
  var shape: Shape
  var isNullable = false
}

private struct EnumShape {
  var name: String?
  var values: [String]
}

private struct ObjectShape {
  var fields: [Field]
  var count = 1
  var name: String?
  var description: String?
}

private struct Field {
  var key: String
  var inferred: Inferred
  var present = 1
  var nulls = 0
  var example: String?
  var spec: Spec?
  var isOnlyInBody = false

  struct Spec {
    var description: String?
    var isRequired: Bool
    var presence: Presence?
    var format: String?
    var enumValues: [String]
    var unlisted: [String] = []
    var conflict: String?

    struct Presence {
      var present: Int
      var total: Int

      var isPartial: Bool {
        present < total
      }
    }

    var isMissingRequired: Bool {
      isRequired && presence?.isPartial == true
    }
  }
}

private func infer(_ value: OrderedJSON) -> Inferred {
  switch value {
  case .null:
    return Inferred(shape: .unknown(.null), isNullable: true)

  case .bool:
    return Inferred(shape: .bool)

  case let .number(raw):
    guard let integer = Int64(raw) else { return Inferred(shape: .double) }
    return Inferred(shape: .int(wide: integer > Int64(Int32.max) || integer < Int64(Int32.min)))

  case let .string(text):
    return Inferred(shape: .string(isDate: looksLikeDate(text)))

  case let .array(elements):
    guard let first = elements.first else {
      return Inferred(shape: .array(Inferred(shape: .unknown(.emptyArray))))
    }
    let element = elements.dropFirst().reduce(infer(first)) { merged, next in merge(merged, infer(next)) }
    return Inferred(shape: .array(element))

  case let .object(members):
    var fields = [Field]()
    for (key, member) in members where !fields.contains(where: { $0.key == key }) {
      let inferred = infer(member)
      fields.append(Field(key: key, inferred: inferred, nulls: member.isNull ? 1 : 0, example: member.example))
    }
    return Inferred(shape: .object(ObjectShape(fields: fields)))
  }
}

private func merge(_ lhs: Inferred, _ rhs: Inferred) -> Inferred {
  let isNullable = lhs.isNullable || rhs.isNullable
  let shape: Shape =
    switch (lhs.shape, rhs.shape) {
    case (.unknown(.mixed), _), (_, .unknown(.mixed)):
      .unknown(.mixed)

    case (.unknown, _):
      rhs.shape

    case (_, .unknown):
      lhs.shape

    case (.bool, .bool):
      .bool

    case let (.int(lhsWide), .int(rhsWide)):
      .int(wide: lhsWide || rhsWide)

    case (.int, .double), (.double, .int), (.double, .double):
      .double

    case let (.string(lhsDate), .string(rhsDate)):
      .string(isDate: lhsDate && rhsDate)

    case let (.enumeration(values), .enumeration):
      .enumeration(values)

    case let (.array(lhsElement), .array(rhsElement)):
      .array(merge(lhsElement, rhsElement))

    case let (.object(lhsObject), .object(rhsObject)):
      .object(merge(lhsObject, rhsObject))

    default:
      .unknown(.mixed)
    }
  return Inferred(shape: shape, isNullable: isNullable)
}

private func merge(_ lhs: ObjectShape, _ rhs: ObjectShape) -> ObjectShape {
  var fields = lhs.fields
  for field in rhs.fields {
    if let index = fields.firstIndex(where: { $0.key == field.key }) {
      fields[index].inferred = merge(fields[index].inferred, field.inferred)
      fields[index].present += field.present
      fields[index].nulls += field.nulls
      fields[index].example = fields[index].example ?? field.example
    } else {
      fields.append(field)
    }
  }
  return ObjectShape(fields: fields, count: lhs.count + rhs.count)
}

private func combine(_ schema: ModelSchema, samples: [OrderedJSON], isInBody: Bool) -> Inferred {
  let present = samples.filter { !$0.isNull }
  var fromBody: Inferred? {
    guard let first = present.first else { return nil }
    return present.dropFirst().reduce(infer(first)) { merged, next in merge(merged, infer(next)) }
  }
  let shape: Shape
  switch schema.kind {
  case .boolean:
    shape = .bool

  case .integer:
    shape = .int(wide: schema.format == "int64" || present.contains(where: isWide))

  case .number:
    shape = .double

  case .string:
    let isDate = schema.format == "date" || schema.format == "date-time"
    shape = schema.enumValues.isEmpty || isDate
      ? .string(isDate: isDate)
      : .enumeration(EnumShape(name: schema.name, values: schema.enumValues))

  case .array:
    let elements = present.flatMap { sample -> [OrderedJSON] in
      if case let .array(elements) = sample {
        return elements
      }
      return []
    }
    if let items = schema.items {
      shape = .array(combine(items, samples: elements, isInBody: isInBody))
    } else if let first = elements.first {
      shape = .array(elements.dropFirst().reduce(infer(first)) { merged, next in merge(merged, infer(next)) })
    } else {
      shape = .array(Inferred(shape: .unknown(.anyInSpec)))
    }

  case .object:
    let objects = present.compactMap { sample -> [(key: String, value: OrderedJSON)]? in
      if case let .object(members) = sample {
        return members
      }
      return nil
    }
    guard !schema.properties.isEmpty else {
      shape = fromBody?.shape ?? .unknown(.anyInSpec)
      break
    }
    let compares = isInBody && !objects.isEmpty
    let count = max(objects.count, 1)
    var fields = [Field]()
    for property in schema.properties {
      let values = objects.compactMap { members in members.first { $0.key == property.name }?.value }
      var field = Field(
        key: property.name,
        inferred: combine(property.schema, samples: values, isInBody: compares && !values.isEmpty),
        present: count,
        nulls: 0,
        example: values.lazy.compactMap(\.example).first,
      )
      field.spec = Field.Spec(
        description: property.description ?? property.schema.description,
        isRequired: property.isRequired,
        presence: compares ? Field.Spec.Presence(present: values.count, total: objects.count) : nil,
        format: property.schema.format,
        enumValues: property.schema.enumValues,
        conflict: conflict(
          of: property.schema,
          isOptional: property.schema.isNullable || !property.isRequired,
          with: values,
        ),
      )
      field.spec?.unlisted = unlistedValues(of: property.schema, in: values)
      if !property.isRequired {
        field.inferred.isNullable = true
      }
      fields.append(field)
    }
    var extraKeys = [String]()
    for members in objects {
      for (key, _) in members where !fields.contains(where: { $0.key == key }) && !extraKeys.contains(key) {
        extraKeys.append(key)
      }
    }
    for key in extraKeys {
      let values = objects.compactMap { members in members.first { $0.key == key }?.value }
      guard let first = values.first else { continue }
      var field = Field(
        key: key,
        inferred: values.dropFirst().reduce(infer(first)) { merged, next in merge(merged, infer(next)) },
        present: values.count,
        nulls: values.count(where: \.isNull),
        example: values.lazy.compactMap(\.example).first,
      )
      field.isOnlyInBody = true
      fields.append(field)
    }
    shape = .object(ObjectShape(fields: fields, count: count, name: schema.name, description: schema.description))

  case .any:
    shape = fromBody?.shape ?? .unknown(.anyInSpec)
  }
  return Inferred(shape: shape, isNullable: schema.isNullable)
}

private func unlistedValues(of schema: ModelSchema, in values: [OrderedJSON]) -> [String] {
  var found = [String]()
  func look(_ schema: ModelSchema, _ value: OrderedJSON) {
    switch (schema.kind, value) {
    case let (.string, .string(text)) where !schema.enumValues.isEmpty && !schema.enumValues.contains(text):
      if !found.contains(text) {
        found.append(text)
      }

    case let (.array, .array(elements)):
      if let items = schema.items {
        for element in elements {
          look(items, element)
        }
      }

    default:
      break
    }
  }
  for value in values {
    look(schema, value)
  }
  return found
}

private func isWide(_ value: OrderedJSON) -> Bool {
  if case .int(wide: true) = infer(value).shape {
    return true
  }
  return false
}

private func conflict(of schema: ModelSchema, isOptional: Bool, with values: [OrderedJSON]) -> String? {
  for value in values {
    let found: String? =
      switch (value, schema.kind) {
      case (.null, _):
        isOptional ? nil : "null"
      case (_, .any), (.bool, .boolean), (.string, .string), (.number, .number), (.array, .array), (.object, .object):
        nil
      case let (.number(raw), .integer):
        Int64(raw) == nil ? "a decimal number" : nil
      case (.bool, _): "a boolean"
      case (.string, _): "a string"
      case (.number, _): "a number"
      case (.array, _): "an array"
      case (.object, _): "an object"
      }
    if let found {
      return found + " in this body"
    }
  }
  return nil
}

private func looksLikeDate(_ text: String) -> Bool {
  let pattern = #"^\d{4}-\d{2}-\d{2}([T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?)?$"#
  return text.range(of: pattern, options: .regularExpression) != nil
}

private struct ModelWriter {
  let language: ModelCodeLanguage

  private var types: [NamedType] = []
  private var usedTypeNames: Set<String> = []
  private var usesUnknown = false
  private var usesSerialName = false
  private var usesSerializable = false

  private struct NamedType {
    var name: String
    var signature: String
    var body: Body

    enum Body {
      case object(ObjectShape)
      case enumeration([String])
    }
  }

  private static let indent = "    "
  private static let commentColumnLimit = 40
  private static let exampleLimit = 24
  private static let enumLimit = 6

  init(language: ModelCodeLanguage) {
    self.language = language
  }

  mutating func write(_ root: Inferred, rootName: String) -> ModelCode {
    usedTypeNames.insert(rootName)
    var lines = [ModelCode.Line]()

    if case let .object(object) = root.shape {
      types.append(NamedType(name: rootName, signature: signature(of: object), body: .object(object)))
    } else {
      let rendered = typeName(of: root, key: rootName + "Item", parent: "")
      lines.append(ModelCode.Line(
        text: "typealias \(rootName) = \(rendered.text)",
        hasUnknownType: rendered.isUnknown,
      ))
      if let note = rendered.note {
        lines[0].text += "  // \(todo)\(note)"
      }
    }

    var index = 0
    while index < types.count {
      if !lines.isEmpty {
        lines.append(ModelCode.Line(text: ""))
      }
      lines.append(contentsOf: declaration(of: types[index]))
      index += 1
    }

    if language == .kotlin {
      var imports = [String]()
      if usesSerialName {
        imports.append("import kotlinx.serialization.SerialName")
      }
      if usesSerializable {
        imports.append("import kotlinx.serialization.Serializable")
      }
      if usesUnknown {
        imports.append("import kotlinx.serialization.json.JsonElement")
      }
      if !imports.isEmpty {
        lines.insert(contentsOf: imports.map { ModelCode.Line(text: $0) } + [ModelCode.Line(text: "")], at: 0)
      }
    }
    return ModelCode(lines: lines)
  }

  private var todo: String {
    language == .kotlin ? "TODO: type unknown: " : ""
  }

  private struct RenderedType {
    var text: String
    var isUnknown = false
    var note: String?
  }

  private mutating func typeName(of inferred: Inferred, key: String, parent: String) -> RenderedType {
    var rendered: RenderedType
    switch inferred.shape {
    case let .unknown(reason):
      usesUnknown = true
      rendered = RenderedType(text: language == .swift ? "<#Type#>" : "JsonElement", isUnknown: true, note: reason.note)

    case .bool:
      rendered = RenderedType(text: language == .swift ? "Bool" : "Boolean")

    case let .int(wide):
      rendered = RenderedType(text: language == .swift ? "Int" : (wide ? "Long" : "Int"))

    case .double:
      rendered = RenderedType(text: "Double")

    case .string:
      rendered = RenderedType(text: "String")

    case let .enumeration(enumeration):
      rendered = RenderedType(text: name(for: enumeration, key: key, parent: parent))

    case let .array(element):
      let item = typeName(of: element, key: Naming.singular(key), parent: parent)
      rendered = item
      rendered.text = language == .swift ? "[\(item.text)]" : "List<\(item.text)>"

    case let .object(object):
      rendered = RenderedType(text: name(for: object, key: key, parent: parent))
    }
    if inferred.isNullable {
      rendered.text += "?"
    }
    return rendered
  }

  private mutating func name(for object: ObjectShape, key: String, parent: String) -> String {
    name(signature: signature(of: object), base: object.name ?? key, parent: parent, body: .object(object))
  }

  private mutating func name(for enumeration: EnumShape, key: String, parent: String) -> String {
    let signature = "enum(\(enumeration.values.joined(separator: "|")))"
    return name(signature: signature, base: enumeration.name ?? key, parent: parent, body: .enumeration(enumeration.values))
  }

  private mutating func name(signature: String, base key: String, parent: String, body: NamedType.Body) -> String {
    let base = Naming.typeName(from: key)
    if let existing = types.first(where: { $0.signature == signature && $0.name.hasSuffix(base) }) {
      return existing.name
    }
    var name = base
    if usedTypeNames.contains(name) || Naming.reservedTypeNames.contains(name) {
      name = parent + base
    }
    var suffix = 2
    while usedTypeNames.contains(name) || Naming.reservedTypeNames.contains(name) {
      name = parent + base + String(suffix)
      suffix += 1
    }
    usedTypeNames.insert(name)
    types.append(NamedType(name: name, signature: signature, body: body))
    return name
  }

  private func signature(of object: ObjectShape) -> String {
    object.fields
      .map { "\($0.key):\(signature(of: $0.inferred))\($0.present < object.count ? "?" : "")" }
      .joined(separator: ",")
  }

  private func signature(of inferred: Inferred) -> String {
    let shape =
      switch inferred.shape {
      case .unknown: "unknown"
      case .bool: "bool"
      case let .int(wide): wide ? "long" : "int"
      case .double: "double"
      case .string: "string"
      case let .enumeration(enumeration): "enum(\(enumeration.values.joined(separator: "|")))"
      case let .array(element): "[\(signature(of: element))]"
      case let .object(object): "{\(signature(of: object))}"
      }
    return shape + (inferred.isNullable ? "?" : "")
  }

  private struct Property {
    var key: String
    var name: String
    var type: RenderedType
    var isOptional: Bool
    var comment: String?
    var documentation: [String] = []
    var isMissingRequired = false
    var unlistedValues: [String] = []
  }

  private mutating func declaration(of type: NamedType) -> [ModelCode.Line] {
    switch type.body {
    case let .object(object): declaration(of: object, named: type.name)
    case let .enumeration(values): enumDeclaration(named: type.name, values: values)
    }
  }

  private mutating func declaration(of object: ObjectShape, named name: String) -> [ModelCode.Line] {
    var usedNames = Set<String>()
    var properties = [Property]()
    for field in object.fields {
      var rendered = typeName(of: field.inferred, key: field.key, parent: name)
      let isMissing = field.present < object.count
      if isMissing, !rendered.text.hasSuffix("?") {
        rendered.text += "?"
      }
      properties.append(Property(
        key: field.key,
        name: Naming.propertyName(from: field.key, language: language, used: &usedNames),
        type: rendered,
        isOptional: rendered.text.hasSuffix("?"),
        comment: comment(for: field, in: object, type: rendered),
        documentation: Self.documentation(field.spec?.description),
        isMissingRequired: field.spec?.isMissingRequired ?? false,
        unlistedValues: field.spec?.unlisted ?? [],
      ))
    }
    let documentation = documentationLines(Self.documentation(object.description), indent: "")
    switch language {
    case .swift: return documentation + swiftStruct(named: name, properties: properties)
    case .kotlin: return documentation + kotlinClass(named: name, properties: properties)
    }
  }

  private mutating func enumDeclaration(named name: String, values: [String]) -> [ModelCode.Line] {
    var used = Set<String>()
    switch language {
    case .swift:
      var lines = [ModelCode.Line(text: "enum \(name): String, Codable {")]
      for value in values {
        let caseName = Naming.propertyName(from: value, language: .swift, used: &used)
        let raw = Naming.unquoted(caseName) == value ? "" : " = \(Naming.quoted(value, language: .swift))"
        lines.append(ModelCode.Line(text: "\(Self.indent)case \(caseName)\(raw)"))
      }
      return lines + [ModelCode.Line(text: "}")]

    case .kotlin:
      usesSerializable = true
      var lines = [ModelCode.Line(text: "@Serializable"), ModelCode.Line(text: "enum class \(name) {")]
      for value in values {
        let constant = Naming.constantName(from: value, used: &used)
        if constant != value {
          usesSerialName = true
          lines.append(ModelCode.Line(text: "\(Self.indent)@SerialName(\(Naming.quoted(value, language: .kotlin)))"))
        }
        lines.append(ModelCode.Line(text: "\(Self.indent)\(constant),"))
      }
      return lines + [ModelCode.Line(text: "}")]
    }
  }

  private static func documentation(_ description: String?) -> [String] {
    guard let description else { return [] }
    let lines = description
      .replacingOccurrences(of: "\r\n", with: "\n")
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .drop { $0.isEmpty }
      .prefix { !$0.isEmpty }
    let safe = lines.map { $0.replacingOccurrences(of: "*/", with: "* /") }
    guard safe.count > documentationLimit else { return Array(safe) }
    return Array(safe.prefix(documentationLimit - 1)) + ["…"]
  }

  private static let documentationLimit = 4

  private func documentationLines(_ text: [String], indent: String) -> [ModelCode.Line] {
    guard !text.isEmpty else { return [] }
    switch language {
    case .swift:
      return text.map { ModelCode.Line(text: "\(indent)/// \($0)") }

    case .kotlin:
      if text.count == 1 {
        return [ModelCode.Line(text: "\(indent)/** \(text[0]) */")]
      }
      return [ModelCode.Line(text: "\(indent)/**")]
        + text.map { ModelCode.Line(text: "\(indent) * \($0)") }
        + [ModelCode.Line(text: "\(indent) */")]
    }
  }

  private func comment(for field: Field, in object: ObjectShape, type: RenderedType) -> String? {
    var parts = [String]()
    if let spec = field.spec, let presence = spec.presence, presence.isPartial {
      let lacks = presence.present == 0 ? "not in this body" : "in \(presence.present) of \(presence.total)"
      parts.append(spec.isRequired ? "required by the spec, " + lacks : lacks)
    }
    if let example = field.example, field.spec?.unlisted.isEmpty ?? true {
      let shown = example.count > Self.exampleLimit ? example.prefix(Self.exampleLimit - 1) + "…" : Substring(example)
      parts.append(String(shown))
    }
    if let conflict = field.spec?.conflict {
      parts.append(conflict)
    }
    if case let .string(isDate) = field.inferred.shape, isDate {
      parts.append("ISO 8601 date")
    } else if let format = field.spec?.format, case .string = field.inferred.shape {
      parts.append(format)
    }
    if let values = field.spec?.enumValues, !values.isEmpty, !Self.isEnumeration(field.inferred) {
      let shown = values.prefix(Self.enumLimit).joined(separator: ", ")
      parts.append("one of: \(shown)\(values.count > Self.enumLimit ? ", …" : "")")
    }
    if let unlisted = field.spec?.unlisted, !unlisted.isEmpty {
      let shown = unlisted.prefix(Self.enumLimit).map { "\"\($0)\"" }.joined(separator: ", ")
      parts.append("\(shown)\(unlisted.count > Self.enumLimit ? ", …" : "") not in the spec's values")
    }
    if let note = type.note {
      parts.append(todo + note)
    } else if field.nulls > 0, field.spec == nil {
      parts.append(object.count > 1 ? "null in \(field.nulls) of \(object.count)" : "can be null")
    }
    if field.present < object.count {
      parts.append("in \(field.present) of \(object.count)")
    }
    if field.isOnlyInBody {
      parts.append("not in the spec")
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  private static func isEnumeration(_ inferred: Inferred) -> Bool {
    switch inferred.shape {
    case .enumeration: true
    case let .array(element): isEnumeration(element)
    default: false
    }
  }

  private func commentColumn(for declarations: [String]) -> Int {
    min(declarations.map(\.count).max() ?? 0, Self.commentColumnLimit) + 2
  }

  private func line(_ declaration: String, property: Property, column: Int) -> ModelCode.Line {
    var text = declaration
    if let comment = property.comment {
      text += String(repeating: " ", count: max(2, column - declaration.count)) + "// " + comment
    }
    return ModelCode.Line(
      text: text,
      hasUnknownType: property.type.isUnknown,
      isMissingRequired: property.isMissingRequired,
      unlistedValues: property.unlistedValues,
    )
  }

  private func swiftStruct(named name: String, properties: [Property]) -> [ModelCode.Line] {
    guard !properties.isEmpty else {
      return [ModelCode.Line(text: "struct \(name): Codable {}  // no keys in the sample")]
    }
    var lines = [ModelCode.Line(text: "struct \(name): Codable {")]
    let declarations = properties.map { "\(Self.indent)let \($0.name): \($0.type.text)" }
    let column = commentColumn(for: declarations)
    for (property, declaration) in zip(properties, declarations) {
      lines.append(contentsOf: documentationLines(property.documentation, indent: Self.indent))
      lines.append(line(declaration, property: property, column: column))
    }
    if properties.contains(where: { Naming.unquoted($0.name) != $0.key }) {
      lines.append(ModelCode.Line(text: ""))
      lines.append(ModelCode.Line(text: "\(Self.indent)enum CodingKeys: String, CodingKey {"))
      for property in properties {
        let plain = Naming.unquoted(property.name) == property.key
        let value = plain ? "" : " = \(Naming.quoted(property.key, language: .swift))"
        lines.append(ModelCode.Line(text: "\(Self.indent)\(Self.indent)case \(property.name)\(value)"))
      }
      lines.append(ModelCode.Line(text: "\(Self.indent)}"))
    }
    lines.append(ModelCode.Line(text: "}"))
    return lines
  }

  private mutating func kotlinClass(named name: String, properties: [Property]) -> [ModelCode.Line] {
    usesSerializable = true
    guard !properties.isEmpty else {
      return [
        ModelCode.Line(text: "@Serializable"),
        ModelCode.Line(text: "class \(name)  // no keys in the sample"),
      ]
    }
    var lines = [ModelCode.Line(text: "@Serializable"), ModelCode.Line(text: "data class \(name)(")]
    let declarations = properties.map { property in
      let fallback = property.isOptional ? " = null" : ""
      return "\(Self.indent)val \(property.name): \(property.type.text)\(fallback),"
    }
    let column = commentColumn(for: declarations)
    for (property, declaration) in zip(properties, declarations) {
      lines.append(contentsOf: documentationLines(property.documentation, indent: Self.indent))
      if Naming.unquoted(property.name) != property.key {
        usesSerialName = true
        lines.append(ModelCode.Line(
          text: "\(Self.indent)@SerialName(\(Naming.quoted(property.key, language: .kotlin)))",
          hasUnknownType: false,
        ))
      }
      lines.append(line(declaration, property: property, column: column))
    }
    lines.append(ModelCode.Line(text: ")"))
    return lines
  }
}

private enum Naming {
  static let reservedTypeNames: Set<String> = [
    "Any",
    "Array",
    "Bool",
    "Boolean",
    "Character",
    "Codable",
    "CodingKey",
    "CodingKeys",
    "Data",
    "Date",
    "Decodable",
    "Dictionary",
    "Double",
    "Encodable",
    "Error",
    "Float",
    "Int",
    "JsonElement",
    "List",
    "Long",
    "Map",
    "Nothing",
    "Optional",
    "Protocol",
    "Result",
    "Self",
    "SerialName",
    "Serializable",
    "Set",
    "String",
    "Type",
    "URL",
    "UUID",
    "Unit",
  ]

  private static let swiftKeywords: Set<String> = [
    "Any",
    "Protocol",
    "Self",
    "Type",
    "as",
    "associatedtype",
    "break",
    "case",
    "catch",
    "class",
    "continue",
    "default",
    "defer",
    "deinit",
    "do",
    "else",
    "enum",
    "extension",
    "fallthrough",
    "false",
    "fileprivate",
    "for",
    "func",
    "guard",
    "if",
    "import",
    "in",
    "init",
    "inout",
    "internal",
    "is",
    "let",
    "nil",
    "operator",
    "precedencegroup",
    "private",
    "protocol",
    "public",
    "repeat",
    "rethrows",
    "return",
    "self",
    "static",
    "struct",
    "subscript",
    "super",
    "switch",
    "throw",
    "throws",
    "true",
    "try",
    "typealias",
    "var",
    "where",
    "while",
  ]

  private static let kotlinKeywords: Set<String> = [
    "as",
    "break",
    "class",
    "continue",
    "do",
    "else",
    "false",
    "for",
    "fun",
    "if",
    "in",
    "interface",
    "is",
    "null",
    "object",
    "package",
    "return",
    "super",
    "this",
    "throw",
    "true",
    "try",
    "typealias",
    "typeof",
    "val",
    "var",
    "when",
    "while",
  ]

  static func propertyName(from key: String, language: ModelCodeLanguage, used: inout Set<String>) -> String {
    let words = words(in: key)
    var name = words.enumerated().map { index, word in
      index == 0 ? lowercasedStart(word) : uppercasedStart(word)
    }.joined()
    if name.isEmpty {
      name = "field"
    }
    if let first = name.first, first.isNumber {
      name = "_" + name
    }
    let base = name
    var suffix = 2
    while used.contains(name) {
      name = base + String(suffix)
      suffix += 1
    }
    used.insert(name)
    let keywords = language == .swift ? swiftKeywords : kotlinKeywords
    return keywords.contains(name) ? "`\(name)`" : name
  }

  static func constantName(from value: String, used: inout Set<String>) -> String {
    var name = words(in: value).map { $0.uppercased() }.joined(separator: "_")
    if name.isEmpty {
      name = "VALUE"
    }
    if let first = name.first, first.isNumber {
      name = "_" + name
    }
    let base = name
    var suffix = 2
    while used.contains(name) {
      name = base + "_" + String(suffix)
      suffix += 1
    }
    used.insert(name)
    return name
  }

  static func typeName(from key: String) -> String {
    var name = words(in: key).map(uppercasedStart).joined()
    if name.isEmpty {
      name = "Item"
    }
    if let first = name.first, first.isNumber {
      name = "_" + name
    }
    return name
  }

  private static let irregularPlurals: [(suffix: String, dropped: Int)] = [
    ("movies", 1),
    ("cookies", 1),
    ("series", 0),
    ("species", 0),
    ("news", 0),
    ("statuses", 2),
    ("children", 3),
  ]

  static func singular(_ key: String) -> String {
    let lowered = key.lowercased()
    if let irregular = irregularPlurals.first(where: { lowered.hasSuffix($0.suffix) }) {
      return String(key.dropLast(irregular.dropped))
    }
    if lowered.hasSuffix("ies"), key.count > 3 {
      return String(key.dropLast(3)) + "y"
    }
    if lowered.hasSuffix("sses") || lowered.hasSuffix("xes") || lowered.hasSuffix("ches") || lowered.hasSuffix("shes") {
      return String(key.dropLast(2))
    }
    if lowered.hasSuffix("s"), !lowered.hasSuffix("ss"), !lowered.hasSuffix("us"), !lowered.hasSuffix("is"), key.count > 1 {
      return String(key.dropLast())
    }
    return key
  }

  static func unquoted(_ name: String) -> String {
    name.hasPrefix("`") && name.hasSuffix("`") ? String(name.dropFirst().dropLast()) : name
  }

  static func quoted(_ text: String, language: ModelCodeLanguage) -> String {
    var literal = "\""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\"": literal += "\\\""
      case "\\": literal += "\\\\"
      case "\n": literal += "\\n"
      case "\r": literal += "\\r"
      case "\t": literal += "\\t"
      case "$" where language == .kotlin: literal += "\\$"
      default: literal.unicodeScalars.append(scalar)
      }
    }
    return literal + "\""
  }

  private static func words(in key: String) -> [String] {
    key
      .split { !($0.isLetter || $0.isNumber) }
      .map(String.init)
  }

  private static func lowercasedStart(_ word: String) -> String {
    let characters = Array(word)
    var run = 0
    while run < characters.count, characters[run].isUppercase {
      run += 1
    }
    guard run > 0 else { return word }
    let rest = characters[run...]
    let startsNextWord = run > 1 && rest.first?.isLowercase == true && !(rest.count == 1 && rest.first == "s")
    let lowered = startsNextWord ? run - 1 : run
    return String(characters[..<lowered]).lowercased() + String(characters[lowered...])
  }

  private static func uppercasedStart(_ word: String) -> String {
    word.prefix(1).uppercased() + word.dropFirst()
  }
}

private indirect enum OrderedJSON {
  case object([(key: String, value: OrderedJSON)])
  case array([OrderedJSON])
  case string(String)
  case number(String)
  case bool(Bool)
  case null

  var isNull: Bool {
    if case .null = self {
      return true
    }
    return false
  }

  var example: String? {
    switch self {
    case let .string(text): Naming.quoted(text, language: .swift)
    case let .number(raw): raw
    case let .bool(value): value ? "true" : "false"
    case .object, .array, .null: nil
    }
  }

  static func parse(_ text: String) -> OrderedJSON? {
    var parser = Parser(bytes: Array(text.utf8))
    parser.skipWhitespace()
    guard let value = parser.value(depth: 0) else { return nil }
    parser.skipWhitespace()
    return parser.isAtEnd ? value : nil
  }

  private struct Parser {
    let bytes: [UInt8]
    var index = 0

    private static let maxDepth = 256

    var isAtEnd: Bool {
      index >= bytes.count
    }

    mutating func skipWhitespace() {
      while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) {
        index += 1
      }
    }

    mutating func value(depth: Int) -> OrderedJSON? {
      guard index < bytes.count, depth < Self.maxDepth else { return nil }
      switch bytes[index] {
      case UInt8(ascii: "{"): return object(depth: depth)
      case UInt8(ascii: "["): return array(depth: depth)
      case UInt8(ascii: "\""): return string().map(OrderedJSON.string)
      case UInt8(ascii: "t"): return literal("true") ? .bool(true) : nil
      case UInt8(ascii: "f"): return literal("false") ? .bool(false) : nil
      case UInt8(ascii: "n"): return literal("null") ? .null : nil
      default: return number()
      }
    }

    private mutating func literal(_ word: String) -> Bool {
      let expected = Array(word.utf8)
      guard index + expected.count <= bytes.count, Array(bytes[index ..< index + expected.count]) == expected else {
        return false
      }
      index += expected.count
      return true
    }

    private mutating func consume(_ byte: UInt8) -> Bool {
      guard index < bytes.count, bytes[index] == byte else { return false }
      index += 1
      return true
    }

    private mutating func object(depth: Int) -> OrderedJSON? {
      index += 1
      var members = [(key: String, value: OrderedJSON)]()
      skipWhitespace()
      if consume(UInt8(ascii: "}")) {
        return .object(members)
      }
      while true {
        skipWhitespace()
        guard index < bytes.count, bytes[index] == UInt8(ascii: "\""), let key = string() else { return nil }
        skipWhitespace()
        guard consume(UInt8(ascii: ":")) else { return nil }
        skipWhitespace()
        guard let member = value(depth: depth + 1) else { return nil }
        members.append((key: key, value: member))
        skipWhitespace()
        if consume(UInt8(ascii: ",")) {
          continue
        }
        return consume(UInt8(ascii: "}")) ? .object(members) : nil
      }
    }

    private mutating func array(depth: Int) -> OrderedJSON? {
      index += 1
      var elements = [OrderedJSON]()
      skipWhitespace()
      if consume(UInt8(ascii: "]")) {
        return .array(elements)
      }
      while true {
        skipWhitespace()
        guard let element = value(depth: depth + 1) else { return nil }
        elements.append(element)
        skipWhitespace()
        if consume(UInt8(ascii: ",")) {
          continue
        }
        return consume(UInt8(ascii: "]")) ? .array(elements) : nil
      }
    }

    private mutating func number() -> OrderedJSON? {
      let start = index
      while index < bytes.count, "+-.eE0123456789".utf8.contains(bytes[index]) {
        index += 1
      }
      guard index > start, let raw = String(bytes: bytes[start ..< index], encoding: .utf8), Double(raw) != nil else {
        return nil
      }
      return .number(raw)
    }

    private mutating func string() -> String? {
      index += 1
      var units = [UInt16]()
      var pending = [UInt8]()
      func flush(_ pending: inout [UInt8], into units: inout [UInt16]) -> Bool {
        guard !pending.isEmpty else { return true }
        guard let text = String(bytes: pending, encoding: .utf8) else { return false }
        units.append(contentsOf: text.utf16)
        pending.removeAll(keepingCapacity: true)
        return true
      }
      while index < bytes.count {
        let byte = bytes[index]
        index += 1
        switch byte {
        case UInt8(ascii: "\""):
          guard flush(&pending, into: &units) else { return nil }
          return String(utf16CodeUnits: units, count: units.count)

        case UInt8(ascii: "\\"):
          guard index < bytes.count, flush(&pending, into: &units) else { return nil }
          let escape = bytes[index]
          index += 1
          switch escape {
          case UInt8(ascii: "\""): units.append(0x22)

          case UInt8(ascii: "\\"): units.append(0x5C)

          case UInt8(ascii: "/"): units.append(0x2F)

          case UInt8(ascii: "b"): units.append(0x08)

          case UInt8(ascii: "f"): units.append(0x0C)

          case UInt8(ascii: "n"): units.append(0x0A)

          case UInt8(ascii: "r"): units.append(0x0D)

          case UInt8(ascii: "t"): units.append(0x09)

          case UInt8(ascii: "u"):
            guard
              index + 4 <= bytes.count, let hex = String(bytes: bytes[index ..< index + 4], encoding: .utf8),
              let unit = UInt16(hex, radix: 16)
            else { return nil }
            index += 4
            units.append(unit)

          default:
            return nil
          }

        default:
          pending.append(byte)
        }
      }
      return nil
    }
  }
}

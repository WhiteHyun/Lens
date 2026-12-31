import Foundation

public struct ModelSchema: Equatable, Sendable {
  public enum Kind: String, Codable, Sendable {
    case object
    case array
    case string
    case integer
    case number
    case boolean
    case any
  }

  public struct Property: Equatable, Sendable {
    public var name: String
    public var schema: ModelSchema
    public var isRequired: Bool
    public var description: String?

    public init(name: String, schema: ModelSchema, isRequired: Bool = false, description: String? = nil) {
      self.name = name
      self.schema = schema
      self.isRequired = isRequired
      self.description = description
    }
  }

  public var kind: Kind
  public var name: String?
  public var description: String?
  public var isNullable: Bool
  public var format: String?
  public var enumValues: [String]
  public var properties: [Property]
  private var itemSchemas: [ModelSchema]

  public var items: ModelSchema? {
    get { itemSchemas.first }
    set { itemSchemas = newValue.map { [$0] } ?? [] }
  }

  public init(
    kind: Kind,
    name: String? = nil,
    description: String? = nil,
    isNullable: Bool = false,
    format: String? = nil,
    enumValues: [String] = [],
    properties: [Property] = [],
    items: ModelSchema? = nil,
  ) {
    self.kind = kind
    self.name = name
    self.description = description
    self.isNullable = isNullable
    self.format = format
    self.enumValues = enumValues
    self.properties = properties
    itemSchemas = items.map { [$0] } ?? []
  }
}

extension ModelSchema: Codable {
  private enum CodingKeys: String, CodingKey {
    case kind = "k"
    case name = "n"
    case description = "d"
    case isNullable = "null"
    case format = "f"
    case enumValues = "e"
    case properties = "p"
    case items = "i"
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      kind: container.decode(Kind.self, forKey: .kind),
      name: container.decodeIfPresent(String.self, forKey: .name),
      description: container.decodeIfPresent(String.self, forKey: .description),
      isNullable: container.decodeIfPresent(Bool.self, forKey: .isNullable) ?? false,
      format: container.decodeIfPresent(String.self, forKey: .format),
      enumValues: container.decodeIfPresent([String].self, forKey: .enumValues) ?? [],
      properties: container.decodeIfPresent([Property].self, forKey: .properties) ?? [],
      items: container.decodeIfPresent(ModelSchema.self, forKey: .items),
    )
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(kind, forKey: .kind)
    try container.encodeIfPresent(name, forKey: .name)
    try container.encodeIfPresent(description, forKey: .description)
    if isNullable {
      try container.encode(true, forKey: .isNullable)
    }
    try container.encodeIfPresent(format, forKey: .format)
    if !enumValues.isEmpty {
      try container.encode(enumValues, forKey: .enumValues)
    }
    if !properties.isEmpty {
      try container.encode(properties, forKey: .properties)
    }
    try container.encodeIfPresent(items, forKey: .items)
  }
}

extension ModelSchema.Property: Codable {
  private enum CodingKeys: String, CodingKey {
    case name = "n"
    case schema = "s"
    case isRequired = "r"
    case description = "d"
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      name: container.decode(String.self, forKey: .name),
      schema: container.decode(ModelSchema.self, forKey: .schema),
      isRequired: container.decodeIfPresent(Bool.self, forKey: .isRequired) ?? false,
      description: container.decodeIfPresent(String.self, forKey: .description),
    )
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(name, forKey: .name)
    try container.encode(schema, forKey: .schema)
    if isRequired {
      try container.encode(true, forKey: .isRequired)
    }
    try container.encodeIfPresent(description, forKey: .description)
  }
}

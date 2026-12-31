import Foundation
import ModelCodeKit

enum SchemaModel {
  static let maximumValues = 1000

  static func make(_ schema: SpecValue, references: inout References) -> ModelSchema? {
    var walk = Walk(references: references)
    let model = walk.model(schema, open: [], depth: 0)
    references = walk.references
    guard let model, model.kind == .object || model.kind == .array else { return nil }
    return model
  }

  static func either(_ options: [ModelSchema]) -> ModelSchema {
    guard var whole = options.first else { return ModelSchema(kind: .any) }
    guard options.count > 1 else { return whole }
    guard options.allSatisfy({ $0.kind == whole.kind }) else { return ModelSchema(kind: .any) }
    for option in options.dropFirst() {
      whole.isNullable = whole.isNullable || option.isNullable
      if whole.format != option.format {
        whole.format = nil
      }
      whole.enumValues = whole.enumValues.isEmpty || option.enumValues.isEmpty
        ? []
        : whole.enumValues + option.enumValues.filter { !whole.enumValues.contains($0) }
      if let items = whole.items, let other = option.items {
        whole.items = combined(items, other)
      }
      for index in whole.properties.indices {
        let name = whole.properties[index].name
        if !option.properties.contains(where: { $0.name == name && $0.isRequired }) {
          whole.properties[index].isRequired = false
        }
        if let other = option.properties.first(where: { $0.name == name }) {
          whole.properties[index].schema = combined(whole.properties[index].schema, other.schema)
        }
      }
      for var property in option.properties where !whole.properties.contains(where: { $0.name == property.name }) {
        property.isRequired = false
        whole.properties.append(property)
      }
    }
    whole.name = nil
    whole.description = nil
    return whole
  }

  private static func combined(_ first: ModelSchema, _ second: ModelSchema) -> ModelSchema {
    guard first != second, first.kind == second.kind else { return first }
    var both = either([first, second])
    if first.name == second.name {
      both.name = first.name
    }
    if first.description == second.description {
      both.description = first.description
    }
    return both
  }

  private struct Walk {
    var references: References
    var remaining: Int = SchemaModel.maximumValues

    mutating func model(_ schema: SpecValue, open: Set<String>, depth: Int) -> ModelSchema? {
      guard depth < SchemaExample.maximumDepth, remaining > 0 else { return nil }
      remaining -= 1
      var schema = schema
      var open = open
      var name: String?
      while let reference = schema["$ref"]?.string {
        guard open.insert(reference).inserted, let target = references.target(reference) else {
          return ModelSchema(kind: .any, name: name ?? Self.name(of: reference))
        }
        name = name ?? Self.name(of: reference)
        schema = target
      }
      guard schema.isObject else {
        return ModelSchema(kind: .any)
      }

      var model: ModelSchema
      if let parts = schema["allOf"]?.items, !parts.isEmpty {
        let models = parts.compactMap { self.model($0, open: open, depth: depth + 1) }
        model = merged(schema, models: models, without: "allOf", open: open, depth: depth)
      } else if let (key, options) = Self.options(of: schema) {
        let choices = options.filter { !isNull($0) }
        guard !choices.isEmpty else {
          return ModelSchema(kind: .any, name: name, isNullable: true)
        }
        let chosen = SchemaModel.either(choices.map {
          self.model($0, open: open, depth: depth + 1) ?? ModelSchema(kind: .any)
        })
        if schema["properties"] != nil {
          model = merged(schema, models: [chosen], without: key, open: open, depth: depth)
        } else {
          model = chosen
        }
        model.isNullable = model.isNullable || choices.count < options.count
      } else {
        model = plain(schema, open: open, depth: depth)
      }

      model.name = name ?? model.name
      model.description = Self.text(schema["description"]) ?? model.description
      model.isNullable = model.isNullable || schema["nullable"] == .bool(true) || Self.allowsNull(schema)
      return model
    }

    private mutating func plain(_ schema: SpecValue, open: Set<String>, depth: Int) -> ModelSchema {
      switch SchemaExample.type(of: schema) {
      case "object":
        let required = Set(schema["required"]?.items.compactMap(\.string) ?? [])
        var properties = [ModelSchema.Property]()
        for property in schema["properties"]?.members ?? [] {
          if property.value["writeOnly"] == .bool(true) {
            continue
          }
          let value = model(property.value, open: open, depth: depth + 1) ?? ModelSchema(kind: .any)
          properties.append(.init(
            name: property.key,
            schema: value,
            isRequired: required.contains(property.key),
            description: property.value["$ref"] == nil ? nil : Self.text(property.value["description"]),
          ))
        }
        return ModelSchema(kind: .object, properties: properties)

      case "array":
        guard schema["prefixItems"] == nil, let items = schema["items"] else { return ModelSchema(kind: .array) }
        return ModelSchema(kind: .array, items: model(items, open: open, depth: depth + 1))

      case "string":
        return ModelSchema(
          kind: .string,
          format: schema["format"]?.string,
          enumValues: schema["enum"]?.items.compactMap(\.string) ?? [],
        )

      case "integer":
        return ModelSchema(kind: .integer, format: schema["format"]?.string)

      case "number":
        return ModelSchema(kind: .number, format: schema["format"]?.string)

      case "boolean":
        return ModelSchema(kind: .boolean)

      default:
        return ModelSchema(kind: .any)
      }
    }

    private mutating func merged(
      _ schema: SpecValue,
      models: [ModelSchema],
      without key: String,
      open: Set<String>,
      depth: Int,
    ) -> ModelSchema {
      var models = models
      if schema["properties"] != nil {
        let own = SpecValue.object(schema.members.filter { $0.key != key })
        if let model = model(own, open: open, depth: depth + 1) {
          models.insert(model, at: 0)
        }
      }
      var object: ModelSchema?
      var other: ModelSchema?
      var objectCount = 0
      for model in models {
        guard model.kind == .object else {
          other = other ?? model
          continue
        }
        objectCount += 1
        guard var whole = object else {
          object = model
          continue
        }
        for property in model.properties {
          if let index = whole.properties.firstIndex(where: { $0.name == property.name }) {
            var replacement = property
            replacement.isRequired = replacement.isRequired || whole.properties[index].isRequired
            whole.properties[index] = replacement
          } else {
            whole.properties.append(property)
          }
        }
        whole.description = whole.description ?? model.description
        whole.isNullable = whole.isNullable && model.isNullable
        object = whole
      }
      guard var whole = object else { return other ?? ModelSchema(kind: .object) }
      if objectCount > 1 {
        whole.name = nil
      }
      let required = Set(schema["required"]?.items.compactMap(\.string) ?? [])
      for index in whole.properties.indices where required.contains(whole.properties[index].name) {
        whole.properties[index].isRequired = true
      }
      return whole
    }

    private mutating func isNull(_ schema: SpecValue) -> Bool {
      guard let schema = references.resolve(schema) else { return false }
      return schema["type"]?.string == "null" || schema["const"] == .null
    }

    private static func options(of schema: SpecValue) -> (key: String, options: [SpecValue])? {
      for key in ["oneOf", "anyOf"] {
        if let options = schema[key]?.items, !options.isEmpty {
          return (key, options)
        }
      }
      return nil
    }

    private static func allowsNull(_ schema: SpecValue) -> Bool {
      schema["type"]?.items.contains { $0.string == "null" } ?? false
    }

    private static func name(of reference: String) -> String? {
      guard let last = reference.split(separator: "/").last, !last.isEmpty else { return nil }
      return String(last).replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
    }

    private static func text(_ value: SpecValue?) -> String? {
      guard let text = value?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
        return nil
      }
      return text
    }
  }
}

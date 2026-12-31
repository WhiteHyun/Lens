import AppKit
import Metal
import QuartzCore
import SwiftUI

@MainActor
struct SeedThemeBackground: View {
  let colors: [SeedThemeCore.Color]
  let saturation: Double
  let intensity: Double
  let noise: Double
  let isDark: Bool
  let texture: Int
  var isInteractive = false

  var body: some View {
    SeedThemeMetalSurface(parameters: SeedThemeRenderParameters(
      colors: colors,
      saturation: saturation,
      intensity: intensity,
      noise: noise,
      isDark: isDark,
      texture: texture,
    ))
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

struct SeedThemeRenderParameters: Equatable {
  let colors: [SeedThemeCore.Color]
  let saturation: Double
  let intensity: Double
  let noise: Double
  let isDark: Bool
  let texture: Int

  @MainActor
  func uniforms(size: CGSize, scale: CGFloat, weight: Double = 1, isActive: Bool = true) -> [SIMD4<Float>] {
    var values = colors.prefix(3).map { color -> SIMD4<Float> in
      let hue = color.hue - floor(color.hue)
      let lightness = min(max(color.lightness, 0), 1)
      let sat = min(max(saturation, 0), 1)
      let q = lightness < 0.5 ? lightness * (1 + sat) : lightness + sat - lightness * sat
      let p = 2 * lightness - q
      func component(_ offset: Double) -> CGFloat {
        var t = hue + offset
        t -= floor(t)
        if t < 1.0 / 6 {
          return p + (q - p) * 6 * t
        }
        if t < 0.5 {
          return q
        }
        if t < 2.0 / 3 {
          return p + (q - p) * (2.0 / 3 - t) * 6
        }
        return p
      }
      let components: [CGFloat] = [component(1.0 / 3), component(0), component(-1.0 / 3), 1]
      let p3 = components.withUnsafeBufferPointer {
        NSColor(colorSpace: .displayP3, components: $0.baseAddress!, count: 4)
      }
      let rgb = p3.usingColorSpace(.extendedSRGB) ?? p3
      return SIMD4(Float(rgb.redComponent), Float(rgb.greenComponent), Float(rgb.blueComponent), 1)
    }
    let count = values.count
    while values.count < 3 {
      values.append(values.first ?? SIMD4(repeating: 0.8))
    }
    values.append(SIMD4(
      Float(min(max(intensity, 0), 1)),
      Float(min(max(noise, 0), 1)),
      isDark ? 1 : 0,
      Float((texture % 4 + 4) % 4),
    ))
    values.append(SIMD4(Float(max(size.width, 1)), Float(max(size.height, 1)), Float(count), Float(scale)))
    let noiseOpacity = SeedThemeTextures.opacity(noise: noise, texture: texture, isActive: isActive)
    values.append(SIMD4(Float(weight), isActive ? 1 : 0.25, noiseOpacity, 0))
    return values
  }
}

struct SeedThemeRenderLayer: Equatable {
  let parameters: SeedThemeRenderParameters
  let weight: Double
}

@MainActor
struct SeedThemeMetalSurface: NSViewRepresentable {
  let layers: [SeedThemeRenderLayer]

  init(parameters: SeedThemeRenderParameters) {
    layers = [.init(parameters: parameters, weight: 1)]
  }

  init(layers: [SeedThemeRenderLayer]) {
    self.layers = layers
  }

  func makeNSView(context _: Context) -> SeedThemeMetalView {
    SeedThemeMetalView(layers: layers)
  }

  func updateNSView(_ view: SeedThemeMetalView, context _: Context) {
    view.update(layers)
  }

  static func dismantleNSView(_ view: SeedThemeMetalView, coordinator _: ()) {
    view.stop()
  }
}

@MainActor
final class SeedThemeMetalView: NSView {
  private var renderLayers: [SeedThemeRenderLayer]
  private let metalLayer: CAMetalLayer = .init()
  private var renderer: SeedThemeMetalRenderer?
  private var commandQueue: (any MTLCommandQueue)?
  private var activityObservers: [any NSObjectProtocol] = []

  init(layers: [SeedThemeRenderLayer]) {
    renderLayers = layers
    super.init(frame: .zero)
    wantsLayer = true
    layer = metalLayer
    metalLayer.isOpaque = false
    metalLayer.pixelFormat = .rgba16Float
    metalLayer.colorspace = CGColorSpace(name: CGColorSpace.extendedSRGB)
    metalLayer.maximumDrawableCount = 3
    metalLayer.framebufferOnly = true
    metalLayer.presentsWithTransaction = false
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    metalLayer.device = device
    commandQueue = device.makeCommandQueue()
    renderer = try? SeedThemeMetalRenderer(device: device, outputFormat: metalLayer.pixelFormat)
  }

  required init?(coder _: NSCoder) {
    nil
  }

  override var isOpaque: Bool {
    false
  }

  override func hitTest(_: NSPoint) -> NSView? {
    nil
  }

  func update(_ layers: [SeedThemeRenderLayer]) {
    renderLayers = layers
    render()
  }

  func stop() {
    for observer in activityObservers {
      NotificationCenter.default.removeObserver(observer)
    }
    activityObservers.removeAll()
  }

  override func layout() {
    super.layout(); render()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    stop()
    if window != nil {
      for name in [
        NSWindow.didBecomeKeyNotification,
        NSWindow.didResignKeyNotification,
        NSWindow.didBecomeMainNotification,
        NSWindow.didResignMainNotification,
      ] {
        activityObservers.append(NotificationCenter.default.addObserver(
          forName: name,
          object: nil,
          queue: .main,
        ) { [weak self] _ in MainActor.assumeIsolated { self?.render() } })
      }
    }
    render()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties(); render()
  }

  private var isWindowActive: Bool {
    var current = window
    while let window = current {
      if window.isKeyWindow || window.isMainWindow {
        return true
      }
      current = window.parent
    }
    return false
  }

  func render() {
    guard bounds.width > 0, bounds.height > 0, let renderer, let commandQueue else { return }
    let scale = window?.backingScaleFactor ?? 2
    metalLayer.contentsScale = scale
    let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
    if metalLayer.drawableSize != size {
      metalLayer.drawableSize = size
    }
    guard let drawable = metalLayer.nextDrawable(), let buffer = commandQueue.makeCommandBuffer() else { return }
    let layers = renderLayers.filter { $0.weight > 0 }
    guard !layers.isEmpty else { return }
    let uniforms = layers.flatMap {
      $0.parameters.uniforms(size: bounds.size, scale: scale, weight: $0.weight, isActive: isWindowActive)
    }
    do {
      try renderer.encode(
        uniforms: uniforms,
        layerCount: layers.count,
        scale: scale,
        into: drawable.texture,
        commandBuffer: buffer,
      )
    } catch { return }
    buffer.present(drawable)
    buffer.commit()
  }
}

@MainActor
final class SeedThemeMetalRenderer {
  static let gradientDimension = 32
  private let device: any MTLDevice
  private let gradientPipeline: any MTLRenderPipelineState
  private let overlayPipeline: any MTLRenderPipelineState
  private let outputPipeline: any MTLRenderPipelineState
  private let textures: [any MTLTexture]
  private(set) var gradientTexture: any MTLTexture
  private(set) var overlayTexture: any MTLTexture

  init(device: any MTLDevice, outputFormat: MTLPixelFormat = .rgba16Float) throws {
    self.device = device
    let library = try device.makeLibrary(source: SeedThemeGradientProgram.source, options: nil)
    func pipeline(vertex: String, fragment: String, format: MTLPixelFormat) throws -> any MTLRenderPipelineState {
      let descriptor = MTLRenderPipelineDescriptor()
      descriptor.vertexFunction = library.makeFunction(name: vertex)
      descriptor.fragmentFunction = library.makeFunction(name: fragment)
      descriptor.colorAttachments[0].pixelFormat = format
      return try device.makeRenderPipelineState(descriptor: descriptor)
    }
    gradientPipeline = try pipeline(
      vertex: "seedThemeVertex",
      fragment: "seedThemeGradientPass",
      format: .rgba16Float,
    )
    overlayPipeline = try pipeline(
      vertex: "seedThemeTextureVertex",
      fragment: "seedThemeOverlayPass",
      format: .rgba16Float,
    )
    outputPipeline = try pipeline(
      vertex: "seedThemeTextureVertex",
      fragment: "seedThemeOutputPass",
      format: outputFormat,
    )
    textures = try SeedThemeTextures.makeMetalTextures(device: device)
    gradientTexture = try Self.texture(device: device, side: Self.gradientDimension)
    overlayTexture = try Self.texture(device: device, side: 100)
  }

  private static func texture(device: any MTLDevice, side: Int) throws -> any MTLTexture {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .rgba16Float,
      width: side,
      height: side,
      mipmapped: false,
    )
    descriptor.usage = [.renderTarget, .shaderRead]
    guard let texture = device.makeTexture(descriptor: descriptor) else { throw RenderError.allocation }
    return texture
  }

  func encode(
    uniforms: [SIMD4<Float>],
    layerCount: Int,
    scale: CGFloat,
    into output: any MTLTexture,
    commandBuffer: any MTLCommandBuffer,
  ) throws {
    guard layerCount > 0, uniforms.count == layerCount * 6 else { throw RenderError.uniforms }
    let overlayDimension = max(1, Int(SeedThemeTextures.periodPoints * scale))
    if overlayTexture.width != overlayDimension {
      overlayTexture = try Self.texture(device: device, side: overlayDimension)
    }
    var count = UInt32(layerCount)
    guard
      let memory = uniforms.withUnsafeBytes({ bytes in
        device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count)
      })
    else { throw RenderError.allocation }
    for (pipeline, target, inputs) in [
      (gradientPipeline, gradientTexture, [any MTLTexture]()),
      (overlayPipeline, overlayTexture, textures),
      (outputPipeline, output, [gradientTexture, overlayTexture]),
    ] {
      let pass = MTLRenderPassDescriptor()
      pass.colorAttachments[0].texture = target
      pass.colorAttachments[0].loadAction = .dontCare
      pass.colorAttachments[0].storeAction = .store
      guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
        throw RenderError.encoder
      }
      encoder.setRenderPipelineState(pipeline)
      encoder.setVertexBuffer(memory, offset: 0, index: 0)
      encoder.setFragmentBuffer(memory, offset: 0, index: 0)
      encoder.setFragmentBytes(&count, length: MemoryLayout<UInt32>.size, index: 1)
      if !inputs.isEmpty {
        encoder.setFragmentTextures(inputs.map(Optional.some), range: 0 ..< inputs.count)
      }
      encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
      encoder.endEncoding()
    }
  }

  private enum RenderError: Error { case allocation, encoder, uniforms }
}

enum SeedThemeGradientProgram {
  static let source = #"""
    #include <metal_stdlib>
    using namespace metal;
    struct SeedThemeUniforms { float4 colors[3]; float4 controls; float4 viewport; float4 blend; };
    struct SeedThemeVertex { float4 position [[position]]; float2 uv; float baseT; };

    struct TextureVertex { float4 position [[position]]; float2 uv; };
    vertex TextureVertex seedThemeTextureVertex(uint id [[vertex_id]]) {
        const float2 uv[4] = {float2(0,0),float2(0,1),float2(1,0),float2(1,1)};
        TextureVertex v;
        v.position = float4(uv[id].x*2-1, 1-uv[id].y*2, 0, 1);
        v.uv = uv[id];
        return v;
    }
    fragment float4 seedThemeTextureFragment(TextureVertex v [[stage_in]], texture2d<float> tile [[texture(0)]]) {
        constexpr sampler nearestClamp(coord::normalized, address::clamp_to_edge, filter::nearest);
        return tile.sample(nearestClamp, v.uv);
    }

    vertex SeedThemeVertex seedThemeVertex(uint id [[vertex_id]], constant SeedThemeUniforms &u [[buffer(0)]]) {
        const float2 uv[4] = {float2(0,0),float2(0,1),float2(1,0),float2(1,1)};
        float2 point = uv[id];
        float ratio = u.viewport.x / u.viewport.y;
        float2 a, b;
        if (ratio > 1) { a = float2(0, .5-.5/ratio); b = float2(1,.5+.5/ratio); }
        else { a = float2(.5-.5*ratio,0); b = float2(.5+.5*ratio,1); }
        float2 direction = b-a;
        SeedThemeVertex v;
        v.position = float4(point.x*2-1, 1-point.y*2, 0, 1);
        v.uv = point;
        // Clamp in the vertex stage, before interpolation.
        v.baseT = clamp(dot(point-a,direction)/dot(direction,direction),0.0f,1.0f);
        return v;
    }

    float decodeSRGB(float x) {
        return abs(x) <= .04045f ? x / 12.92f : sign(x)*pow((abs(x)+.055f)/1.055f,2.4f);
    }
    float encodeSRGB(float x) {
        return abs(x) <= .0031308f ? x*12.92f : sign(x)*(1.055f*pow(abs(x),1.0f/2.4f)-.055f);
    }
    float3 toLab(float3 encoded) {
        float3 rgb = float3(decodeSRGB(encoded.x),decodeSRGB(encoded.y),decodeSRGB(encoded.z));
        float3 lms = float3(dot(rgb,float3(.4122214708f,.5363325363f,.0514459929f)),
                            dot(rgb,float3(.2119034982f,.6806995451f,.1073969566f)),
                            dot(rgb,float3(.0883024619f,.2817188376f,.6299787005f)));
        lms = sign(lms)*pow(abs(lms),float3(1.0f/3.0f));
        return float3(dot(lms,float3(.2104542553f,.7936177850f,-.0040720468f)),
                      dot(lms,float3(1.9779984951f,-2.4285922050f,.4505937099f)),
                      dot(lms,float3(.0259040371f,.7827717662f,-.8086757660f)));
    }
    float3 fromLab(float3 lab) {
        float3 lms = float3(lab.x + .3963377774f*lab.y + .2158037573f*lab.z,
                            lab.x - .1055613458f*lab.y - .0638541728f*lab.z,
                            lab.x - .0894841775f*lab.y - 1.2914855480f*lab.z);
        lms = lms*lms*lms;
        return float3(dot(lms,float3(4.0767416621f,-3.3077115913f,.2309699292f)),
                      dot(lms,float3(-1.2684380046f,2.6097574011f,-.3413193965f)),
                      dot(lms,float3(-.0041960863f,-.7034186147f,1.7076147010f)));
    }
    float4 themeGradientStraight(SeedThemeVertex v, constant SeedThemeUniforms &u) {
        bool dark = u.controls.z > .5f;
        int count = int(u.viewport.z);
        if (count == 0) return float4(0);
        float alpha = .2f + .55f*u.controls.x;
        float3 first = toLab(u.colors[0].rgb);
        float3 second = count > 1 ? toLab(u.colors[1].rgb) : first;
        float3 rgb = fromLab(mix(first,second,clamp(v.baseT*(4.0f/3.0f),0.0f,1.0f)));
        float combinedAlpha = alpha;
        if (count > 2) {
            // Transparent top color shares the third color's RGB, avoiding a black fade.
            float overlayAlpha = v.uv.y*alpha;
            float3 overlay = fromLab(toLab(u.colors[2].rgb));
            combinedAlpha = alpha*(1-overlayAlpha)+overlayAlpha;
            rgb = (overlay*overlayAlpha+rgb*alpha*(1-overlayAlpha))/combinedAlpha;
        }
        rgb = float3(encodeSRGB(rgb.x),encodeSRGB(rgb.y),encodeSRGB(rgb.z));
        float underlayAlpha = min(alpha,.5f)*(dark ? .35f : 1.0f);
        float3 underlay = float3(dark ? 0.0f : 1.0f);
        float resultAlpha = combinedAlpha+underlayAlpha*(1-combinedAlpha);
        float3 premultiplied = rgb*combinedAlpha+underlay*underlayAlpha*(1-combinedAlpha);

        return float4(premultiplied / max(resultAlpha, .00001f), resultAlpha);
    }

    float4 themeTexture(SeedThemeVertex v, constant SeedThemeUniforms &u,
                        array<texture2d<float>,4> tiles) {
        constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
        int kind = clamp(int(u.controls.w), 0, 3);
        float2 repeated = fract(v.uv * u.viewport.xy / 100.0f);
        // GPU nearest preprocessing preserves the rasterizer's tie behavior at 1x.
        // Explicit normalized coordinates choose different source pixels at ties.
        float4 texel = tiles[kind].sample(linearClamp, repeated);
        const float weights[4] = {.8f,.15f,.6f,.4f};
        float factor = u.controls.y * weights[kind] * u.blend.y;
        // The source image is premultiplied. overlayFragment unpremultiplies
        // and reapplies its scaled alpha, equivalent to scaling the whole texel.
        return texel * factor;
    }

    fragment float4 reconstructedThemeFragment(
        SeedThemeVertex v [[stage_in]], constant SeedThemeUniforms *layers [[buffer(0)]],
        constant uint &count [[buffer(1)]], array<texture2d<float>,4> tiles [[texture(0)]]) {
        float4 gradient = float4(0), texture = float4(0);
        for (uint index = 0; index < count; index++) {
            // Original gradientFragment mixes straight layer RGBA, then premultiplies.
            // overlayFragment mixes its already-premultiplied texture samples.
            gradient += themeGradientStraight(v,layers[index]) * layers[index].blend.x;
            texture += themeTexture(v,layers[index],tiles) * layers[index].blend.x;
        }
        gradient.rgb *= gradient.a;
        // renderFragment. Preserve alpha for the NSVisualEffectView behind this layer.
        return texture * (1-gradient.a+gradient) + (1-texture.a)*gradient;
    }

    fragment float4 seedThemeGradientPass(
        SeedThemeVertex v [[stage_in]], constant SeedThemeUniforms *layers [[buffer(0)]],
        constant uint &count [[buffer(1)]]) {
        float4 gradient = float4(0);
        for (uint index = 0; index < count; index++)
            gradient += themeGradientStraight(v, layers[index]) * layers[index].blend.x;
        gradient.rgb *= gradient.a;
        return gradient;
    }

    fragment float4 seedThemeOverlayPass(
        TextureVertex v [[stage_in]], constant SeedThemeUniforms *layers [[buffer(0)]],
        constant uint &count [[buffer(1)]], array<texture2d<float>,4> tiles [[texture(0)]]) {
        constexpr sampler nearestClamp(coord::normalized, address::clamp_to_edge, filter::nearest);
        float4 overlay = float4(0);
        for (uint index = 0; index < count; index++) {
            int kind = clamp(int(layers[index].controls.w), 0, 3);
            // Opacity and transition are applied BEFORE RGBA16Float storage.
            overlay += tiles[kind].sample(nearestClamp, v.uv) * layers[index].blend.z * layers[index].blend.x;
        }
        return overlay;
    }

    fragment float4 seedThemeOutputPass(
        TextureVertex v [[stage_in]], constant SeedThemeUniforms &u [[buffer(0)]],
        texture2d<float> gradientTexture [[texture(0)]], texture2d<float> overlayTexture [[texture(1)]]) {
        constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
        float4 gradient = gradientTexture.sample(linearClamp, v.uv);
        float2 repeated = fract(v.uv * u.viewport.xy / 100.0f);
        float4 overlay = overlayTexture.sample(linearClamp, repeated);
        return overlay * (1-gradient.a+gradient) + (1-overlay.a)*gradient;
    }
    """#
}

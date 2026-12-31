import Foundation

public nonisolated enum IntroAudioSynthesis {
  public static let duration: TimeInterval = 21.336
  public static let sampleRate = 48000
  public static let preparedWAV: Task<Data, Never> = Task.detached(priority: .userInitiated) {
    makeWAV()
  }

  private static let envelopePoints: [(time: Double, gain: Double)] = [
    (0, 0),
    (0.15, 0.012),
    (1, 0.30),
    (3, 0.32),
    (4, 0.36),
    (5, 0.68),
    (6, 0.96),
    (8, 0.86),
    (13, 0.92),
    (15, 0.76),
    (16, 0.60),
    (17, 0.29),
    (18, 0.10),
    (19, 0.015),
    (20, 0.001),
    (duration, 0),
  ]

  public static func envelope(at time: TimeInterval) -> Double {
    guard time.isFinite, time > 0, time < duration else { return 0 }
    for index in 1 ..< envelopePoints.count where time <= envelopePoints[index].time {
      let previous = envelopePoints[index - 1]
      let next = envelopePoints[index]
      let progress = (time - previous.time) / (next.time - previous.time)
      let smooth = progress * progress * (3 - 2 * progress)
      return previous.gain + (next.gain - previous.gain) * smooth
    }
    return 0
  }

  public static func makeWAV(sampleRate: Int = sampleRate) -> Data {
    precondition(sampleRate >= 8000 && sampleRate <= 96000)
    let frameCount = Int((duration * Double(sampleRate)).rounded())
    let frequencies = [110.0, 164.8138, 220.0, 293.6648, 391.9954, 493.8833]
    let weights = [0.12, 0.18, 0.25, 0.24, 0.19, 0.10]
    var voices = frequencies.enumerated().map { index, frequency in
      StereoVoice(
        frequency: frequency,
        weight: weights[index],
        phase: Double(index) * 1.127,
        sampleRate: sampleRate,
      )
    }
    var samples = [Int16](repeating: 0, count: frameCount * 2)
    for frame in 0 ..< frameCount {
      var left = 0.0
      var right = 0.0
      for index in voices.indices {
        let value = voices[index].next()
        left += value.left
        right += value.right
      }
      let gain = envelope(at: Double(frame) / Double(sampleRate)) * 0.70
      samples[frame * 2] = Int16((min(1, max(-1, left * gain)) * 32767).rounded()).littleEndian
      samples[frame * 2 + 1] = Int16((min(1, max(-1, right * gain)) * 32767).rounded()).littleEndian
    }

    let byteCount = UInt32(samples.count * MemoryLayout<Int16>.size)
    var data = Data("RIFF".utf8)
    appendLittleEndian(byteCount + 36, to: &data)
    data.append(contentsOf: "WAVEfmt ".utf8)
    appendLittleEndian(UInt32(16), to: &data)
    appendLittleEndian(UInt16(1), to: &data)
    appendLittleEndian(UInt16(2), to: &data)
    appendLittleEndian(UInt32(sampleRate), to: &data)
    appendLittleEndian(UInt32(sampleRate * 4), to: &data)
    appendLittleEndian(UInt16(4), to: &data)
    appendLittleEndian(UInt16(16), to: &data)
    data.append(contentsOf: "data".utf8)
    appendLittleEndian(byteCount, to: &data)
    samples.withUnsafeBytes { data.append(contentsOf: $0) }
    return data
  }

  private static func appendLittleEndian(_ value: some FixedWidthInteger, to data: inout Data) {
    var littleEndian = value.littleEndian
    withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
  }

  private struct StereoVoice {
    var leftReal: Double
    var leftImaginary: Double
    var rightReal: Double
    var rightImaginary: Double
    let leftStepReal: Double
    let leftStepImaginary: Double
    let rightStepReal: Double
    let rightStepImaginary: Double
    let weight: Double

    init(frequency: Double, weight: Double, phase: Double, sampleRate: Int) {
      leftReal = cos(phase)
      leftImaginary = sin(phase)
      rightReal = cos(phase + .pi / 2)
      rightImaginary = sin(phase + .pi / 2)
      let step = 2 * Double.pi * frequency / Double(sampleRate)
      leftStepReal = cos(step)
      leftStepImaginary = sin(step)
      rightStepReal = cos(step * 1.0003)
      rightStepImaginary = sin(step * 1.0003)
      self.weight = weight
    }

    mutating func next() -> (left: Double, right: Double) {
      let left = harmonicSample(real: leftReal, imaginary: leftImaginary) * weight
      let right = harmonicSample(real: rightReal, imaginary: rightImaginary) * weight
      let nextLeftReal = leftReal * leftStepReal - leftImaginary * leftStepImaginary
      leftImaginary = leftReal * leftStepImaginary + leftImaginary * leftStepReal
      leftReal = nextLeftReal
      let nextRightReal = rightReal * rightStepReal - rightImaginary * rightStepImaginary
      rightImaginary = rightReal * rightStepImaginary + rightImaginary * rightStepReal
      rightReal = nextRightReal
      return (left, right)
    }

    private func harmonicSample(real: Double, imaginary: Double) -> Double {
      let second = 2 * imaginary * real
      let third = 3 * imaginary - 4 * imaginary * imaginary * imaginary
      return imaginary + 0.40 * second + 0.20 * third
    }
  }
}

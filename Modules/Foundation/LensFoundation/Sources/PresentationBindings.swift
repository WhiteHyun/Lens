extension Optional {
  public var isPresented: Bool {
    get { self != nil }
    set {
      if !newValue {
        self = nil
      }
    }
  }
}

import ProxyEngine

public enum AndroidSetupSnippets {
  public static let certificateFileName = "ProxyApp_CA.crt"

  public static let proxyOffCommand = "adb shell settings put global http_proxy :0"

  public static let networkSecurityConfigPath = "res/xml/network_security_config.xml"

  public static let networkSecurityConfig = """
    <?xml version="1.0" encoding="utf-8"?>
    <network-security-config>
        <debug-overrides>
            <trust-anchors>
                <certificates src="user" />
            </trust-anchors>
        </debug-overrides>
    </network-security-config>
    """

  public static let manifestAttribute = """
    android:networkSecurityConfig="@xml/network_security_config"
    """

  public static func certificateURL(for endpoint: ProxyEndpoint) -> String {
    "http://\(endpoint.urlAuthority)/ca.crt"
  }

  public static func proxyCommand(for endpoint: ProxyEndpoint) -> String {
    "adb shell settings put global http_proxy \(endpoint.displayAddress)"
  }

  public static func openCertificateCommand(url: String) -> String {
    "adb shell am start -a android.intent.action.VIEW -d \(url)"
  }
}

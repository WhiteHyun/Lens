# Security

Lens decrypts HTTPS traffic and installs a helper that runs as root, so please report a weakness privately.

[Report a vulnerability](https://github.com/WhiteHyun/Lens/security/advisories/new) on GitHub. Don't open a public issue for it. Include the Lens version, the macOS version, and the steps that show the problem. Leave out real captured traffic, certificates and tokens.

Only the latest release gets fixes. Lens updates itself, so a fix ships as a new release and its advisory is published afterwards.

Reports about these are especially useful:

- reaching the proxy, or the services of this Mac through it, from a device that wasn't allowed
- another user or process reading the certificate authority's private key, a file only its owner can read (`~/Library/Application Support/Lens/ca_key.p8`)
- another process using the helper, the core's socket or the MCP server without permission
- captured traffic or credentials leaving the Mac

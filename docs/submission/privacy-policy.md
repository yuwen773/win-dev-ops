# Win Dev Ops Suite privacy policy

*Draft for publisher approval.*

Win Dev Ops Suite runs diagnostics and authorized maintenance on your Windows computer. The plugin uses the information described below to diagnose workstation problems, preview changes, and restore settings when you request a rollback.

## Information used on your device

- **Storage and installed software.** Checks may read drive and directory metadata, file paths and locks, process and application names, install locations, shortcuts, and relevant Windows registry entries.
- **Network.** Checks may read adapter and proxy configuration, IP and DNS addresses, gateway addresses, Wi-Fi network names and access-point identifiers, and connection test results. Network profiles can store selected configuration and match criteria on your device.
- **Performance and tools.** Checks may read memory and process information, power and battery settings, system configuration, tool versions, PATH, and user or machine environment variables. Reports can include account names within paths, internal addresses, or other identifiers.
- **Changes and recovery.** When you authorize maintenance, local backups and undo files may contain the original settings needed to restore the system. This can include original proxy or environment values. Keep recovery files private. The network logger masks supported proxy credential formats and hides the automatic configuration URL. Environment reports attempt to mask recognized secret names and values. Review any output before sharing it.

## Information that leaves your device

The plugin package has no publisher-operated telemetry or report upload service. When you run a specialist network diagnosis, it can send DNS, ping, trace, and HTTP requests to your router, configured resolvers, and public diagnostic endpoints. Depending on the selected workflow, these can include public DNS services, Akamai, Google, IPIP and ipify. The requests can disclose your source address, request timing, and DNS lookup names to the relevant providers and network operators.

Bandwidth tests can contact Cloudflare, Nanjing University and a configured download provider, which defaults to a Tencent download endpoint. Upload tests send a generated test payload. In the main network audit, `-SkipSpeedtest` skips bandwidth tests while DNS and other connectivity probes still run. Some connectivity tests intentionally bypass configured application proxies to measure a direct connection. The environment baseline exporter can also invoke Windows Package Manager against its configured package sources. Use `-SkipWinget` to skip that step.

Prompts, command output, and files included in a ChatGPT or Codex conversation are handled by the host under the applicable account or organization settings and terms. Public GitHub issues expose the issue text, attachments, and account name to the project maintainers, GitHub, and other visitors. Use a short, redacted excerpt when asking for help. [OpenAI privacy information](https://openai.com/policies/privacy-policy/) · [GitHub privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement)

## Retention and controls

Persistent reports, profiles, backups, and undo files are stored on your device, usually under `%LOCALAPPDATA%` or in the output directory you choose. Their retention is managed on your device. Review the output path after each run and remove reports, profiles, or exports when you no longer need them. Keep recovery files until you have finished any rollback. You can run only the checks you need, skip supported probes, decline changes or elevation, and choose what to share with the assistant or in a support request.

## Publisher and contact

For general questions, see the [support guide](support.md). The publisher's identity, private privacy contact, effective date, and support-message retention policy will be added before publication.

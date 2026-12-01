import Foundation

/// Removes what names a network or an account from text that the journal keeps.
///
/// A journal leaves the device: a reader copies it into a bug report or shares it.
/// So a detail keeps no IP address, no `.local` host name and no Hugging Face token.
/// Each one becomes a placeholder that says what was there, and the rest of the
/// sentence stays as it was, so the reason is still readable.
///
/// The patterns err towards removing too much. A bare `::` in prose reads as an IPv6
/// address and goes; a clock time (`12:34:56`) and a version (`1.15.1`) stay, because
/// neither has the shape of an address.
public enum IncidentScrubber {
    public static func scrub(_ text: String) -> String {
        rules.reduce(text) { text, rule in
            text.replacingOccurrences(
                of: rule.pattern,
                with: rule.placeholder,
                options: [.regularExpression, .caseInsensitive]
            )
        }
    }

    /// In this order, and the order is load-bearing. IPv4 goes before IPv6: an
    /// address that embeds one (`::ffff:192.168.1.42`) would otherwise lose only its
    /// first group to the IPv6 rule and leave `168.1.42` behind.
    private static let rules: [(pattern: String, placeholder: String)] = [
        (token, "<token>"),
        (ipv4, "<address>"),
        (ipv6, "<address>"),
        (localHost, "<host>"),
    ]

    /// A Hugging Face access token: `hf_` and the key. Eight characters at least, so a
    /// name such as `hf_auth` stays.
    private static let token = #"(?<![A-Za-z0-9])hf_[A-Za-z0-9]{8,}"#

    /// Four dotted numbers, and not part of a longer dotted run, so a five-part
    /// version number stays. A full stop after the address still ends the sentence.
    private static let ipv4 = #"(?<![0-9.])(?:[0-9]{1,3}\.){3}[0-9]{1,3}(?!\.?[0-9])"#

    /// Eight groups, or any run of groups around `::`, with an optional zone
    /// (`%en0`, `%25en0`). A colon may come before the address, as in
    /// `peer:2001:db8::42`, so the lookbehind does not refuse one. The colon in the
    /// lookahead keeps a longer run of groups whole.
    private static let ipv6 =
        #"(?<![0-9A-Za-z.])(?:[0-9A-F]{1,4}(?::[0-9A-F]{1,4}){7}"#
            + #"|(?:[0-9A-F]{1,4}(?::[0-9A-F]{1,4})*)?::(?:[0-9A-F]{1,4}(?::[0-9A-F]{1,4})*)?)"#
            + #"(?:%[0-9A-Za-z._-]+)?(?![0-9A-Za-z:])"#

    /// A multicast DNS name: one or more labels and `.local`. `.localhost` is not one.
    private static let localHost =
        #"(?<![0-9A-Za-z-])[0-9A-Za-z](?:[0-9A-Za-z-]*[0-9A-Za-z])?"#
            + #"(?:\.[0-9A-Za-z](?:[0-9A-Za-z-]*[0-9A-Za-z])?)*\.local(?![0-9A-Za-z-])"#
}

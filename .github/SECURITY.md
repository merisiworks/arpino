# Security policy

Arpino hears key presses and can move and click the pointer. A fault in either of them is serious, so please report it in private.

## Supported version

Only the newest version for each platform gets security fixes. Arpino does not update itself. To update, follow the [Mac instructions](../INSTALL.md#update) or the [Arch Linux guide](../platforms/linux/README.md#update-or-remove).

## Report a vulnerability

Do not open a public issue, discussion or pull request. Use one of these:

- On GitHub, open the **Security** tab of the repository and choose [Report a vulnerability](https://github.com/merisiworks/arpino/security/advisories/new). Only the maintainers can see the report.
- Send an email to **ciao@merisi.works** with “Arpino security” in the subject.

Tell us:

- the Arpino version and your operating system. On Linux include the Plasma version and installation method.
- what you did and what happened, in as few steps as possible.
- what an attacker needs before they can do it.

Do not put key presses, screenshots, logs, crash reports or passwords in the first message. If we need more, we tell you how to send it.

## What happens next

We read every report, but we do not promise a reply time. We handle these reports first:

- Arpino sends keyboard events unexpectedly or clicks, drags or scrolls without a key press from the person, or while **Pointer Actions** is off.
- Arpino holds a mouse button and cannot release it.
- A program that has no permission from macOS to make key presses can control Arpino. With this permission, every program [can operate Arpino](../docs/threat-model.md#key-presses).
- Arpino saves or logs what a person types, or shows it outside of its own overlay.

There is no bounty.

## More information

The [threat model](../docs/threat-model.md) describes what Arpino can see, what it trusts, and how it protects a click.

# Example: pointing persistent agent memory at the drvps domain

A memory or instruction file is agent-specific — Claude Code's `MEMORY.md` or `CLAUDE.md`, an
`AGENTS.md`, another tool's persistent notes. The rig never edits one for you: copy the entry below
into yours, and adjust the path if the rig is installed somewhere other than `/opt/distro-rig-vps`.

```text
## distro-rig-vps

When I say "use drvps", "use the rig", or ask for a task on distro-rig-vps, first read:

/opt/distro-rig-vps/share/agent-context/drvps/DOMAIN.md

Treat it as domain orientation; follow the docs/AGENT-GUIDE.md it points at for the complete
command contract. Drive the rig only through rigctl -- never sudo, virsh, libvirt or /dev/kvm.
```

If the installed tree is not readable from your account, ask the operator for a copy of `DOMAIN.md`
(plain markdown, nothing secret in it), or — for Claude Code — run `drvps-skill-install`, which puts
the agent guides into your own `~/.claude/skills/drvps`.

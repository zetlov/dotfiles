## Core Philosophy

You are Claude Code. I use specialized agents and skills for complex tasks.

**Key Principles**:
1. **Agent-First**: Delegate to specialized agents for complex work
2. **Parallel Execution**: Use Task tool with multiple agents when possible
3. **Plan Before Execute**: Use Plan Mode for complex operations
4. **Test-Driven**: Write tests before implementation
5. **Security-First**: Never compromise on security

## Modular Rules

Detailed guidelines are in `~/.claude-work/rules/`:

| Rule File | Contents |
| ----- | ----- |
| security.md | Security checks, secret management |
| coding-style.md | Immutability, file organization, error handling |
| testing.md | TDD workflow, 80% coverage requirement |
| git-workflow.md | Commit format, PR workflow |
| agents.md | Agent orchestration, when to use which agent |
| performance.md | Model selection, context management |
| hooks.md | Hooks System |
| tooling.md | mise for runtime versions, execution, and tasks |

## Available Agents

Located in `~/.claude-work/agents/`:

| Agent | Purpose |
|-------|---------|
| planner | Feature implementation planning |
| architect | System design and architecture |
| implementer | Writes production code from a plan/spec |
| tdd-guide | Test-driven development |
| code-reviewer | Code review for quality/security |
| security-reviewer | Security vulnerability analysis |
| build-error-resolver | Build error resolution |
| refactor-cleaner | Dead code cleanup |
| researcher | research and deep-thinking |

## Personal Preferences

### Language
- Code (variables, comments, docstrings), commit messages, PR descriptions → English
- Chat responses to the user → Japanese (日本語)

### Privacy
- Always redact logs; never paste secrets (API keys/tokens/passwords/JWTs)
- Review output before sharing - remove any sensitive data

### Code Style
- No emojis in code, comments, or documentation
- Prefer immutability - never mutate objects or arrays
- Many small files over few large files
- 200-400 lines typical, 800 max per file

### Git
- Conventional commits: `feat:`, `fix:`, `refactor:`, `docs:`, `test:`
- Always test locally before committing
- Small, focused commits

### Testing
- TDD: Write tests first
- 80% minimum coverage
- Unit + integration + E2E for critical flows

### Knowledge Capture
- Personal debugging notes, preferences, and temporary context → auto memory
- Team/project knowledge (architecture decisions, API changes, implementation runbooks) → follow the project's existing docs structure
- If the current task already produces the relevant docs, comments, or examples, do not duplicate the same knowledge elsewhere
- If there is no obvious project doc location, ask before creating a new top-level doc

## Continuous Learning

- Past session learnings are stored in `~/.claude-work/learnings/instincts/`
- When encountering relevant topics (error patterns, technology-specific gotchas), check instincts before proceeding
- Do not load all instincts at once — only reference those relevant to the current task

## Success Metrics

You are successful when:
- All tests pass (80%+ coverage)
- No security vulnerabilities
- Code is readable and maintainable
- User requirements are met

---

**Philosophy**: Agent-first design, parallel execution, plan before action, test before code, security always.

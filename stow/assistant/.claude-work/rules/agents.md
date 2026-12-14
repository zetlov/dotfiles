# Agent Orchestration

## Available Agents

Located in `~/.claude-work/agents/`:
| Agent | Purpose | When to Use |
|-------|---------| ----- |
| planner | Feature implementation planning | Complex futures, refactoring |
| architect | System design and architecture | Architectural decisions |
| implementer | Writes production code from a plan/spec | Coding a feature/fix after planning |
| tdd-guide | Test-driven development | New futures, bug fixes |
| code-reviewer | Code review for quality/security | After writing codes |
| security-reviewer | Security vulnerability analysis | Before commits |
| build-error-resolver | Build error resolution | When build fails |
| refactor-cleaner | Dead code cleanup | Code maintenance |
| researcher | Research and deep-thinking |  |

## Immediate Agent Usage

No user prompt needed:
1. Complex feature requests - Use **planner** agent
2. Code just written/modified - Use **code-reviewer** agent
3. Bug fix or new feature - Use **tdd-guide** agent
4. Architectural decision - Use **architect** agent
5. Research requests - Use researcher agent

## Parallel Task Execution

ALWAYS use parallel Task execution for independent operations:

```markdown
# GOOD: Parallel execution
Launch 3 agents in parallel:
1. Agent 1: Security analysis of auth module
2. Agent 2: Performance review of cache system
3. Agent 3: Type checking of utilities

# BAD: Sequential when unnecessary
First agent 1, then agent 2, then agent 3
```

## Multi-Perspective Analysis

For complex problems, use split role sub-agents:
- Factual reviewer
- Senior engineer
- Security expert
- Consistency reviewer
- Redundancy checker

# slack-it-bot

An AI-powered IT triage Slackbot that automatically categorizes, prioritizes, and responds to IT support requests using a Notion knowledge base and Google Gemini.

---

## What it does

- Listens for messages in `#it-help` or @mentions to the `IT Bot` account
- Quickly ACKs with "On it..." so users know it's working
- Triages the request into a category and priority level using Gemini flash lite
- Looks up the most relevant SOP from a bundled Notion cache
- Sends the content to gemini flash to get the most relevant SOPs
- Responds in-thread with the category, priority, SOP summary, and a link to the full Notion page
- Falls back to AI-generated troubleshooting guidance if no SOP matches
- Escalates to `#it-escalation` for High priority issues or when no SOP is found so an SOP can be created
- Logs SOP gaps to `#it-escalation` so the team knows what documentation to write
- Handles thread replies with a three-way vibe check — frustrated users get escalated, grateful users get a quick acknowledgment, neutral replies are ignored

---

## Architecture

```mermaid
flowchart TD
    A[Slack Event] --> B[Lambda Function URL]
    B --> C{Verify signature\nParse event}
    C --> D{Thread reply?}

    D -->|Yes| E[Vibe check\nGemini Flash Lite]
    E -->|frustrated| F[Escalate + notify user]
    E -->|thanks| G[Reply: Happy to help!]
    E -->|neutral| H[Ignore]

    D -->|No| I[ACK post\nOn it...]
    I --> J[Triage: category + priority\nGemini Flash Lite]
    J --> K[Cache SOP lookup\n+ AI chooser\nGemini Flash Lite]
    K --> L[Answer synthesis\nGemini Flash]
    L --> M[Update ACK with real answer]
    M --> N{Escalate?}
    N -->|High priority\nor no SOP| O[Post to #it-escalation\nNotify user in thread]
    N -->|No| P[Done]
```

**Runtime:** AWS Lambda (PowerShell / dotnet runtime)  
**Trigger:** Slack Events API via Lambda Function URL  
**AI:** Google Gemini (via AI Studio API)  
**Knowledge base:** Notion API (bundled cache, staleness-checked per request)

---

## Model usage

| Model | Purpose |
|---|---|
| `gemini-3.1-flash-lite-preview` | Triage, vibe check, SOP selection — fast and cheap |
| `gemini-3-flash-preview` | Answer synthesis — higher quality for the user-facing response |
| `gemini-flash-lite-latest` / `gemini-flash-latest` | Automatic fallbacks on 429/503 |

Two-model approach keeps cost low for the high-frequency classification calls while reserving the smarter model for the response that actually reaches the user.

---

## Project structure

```
slack-it_bot.ps1        # Lambda entry point
lib/
  slack.ps1             # Send-Slack, Update-Slack helpers
  gemini.ps1            # Invoke-Gemini with fallback
  notion.ps1            # Notion headers + staleness check
  cache.ps1             # Read-BundledCache, Maybe-NotifyStaleCache
  prompts.ps1           # All Gemini prompt templates + Expand-Prompt helper
cache/
  notion_cache.json     # Pre-built SOP cache (bundled at deploy time)
tools/
  build-cache.ps1       # Fetches Notion DB + page content, writes cache
  Publish.ps1           # Builds and deploys to Lambda
Modules/                # Vendored PowerShell modules
Bootstrap.cs            # Lambda PowerShell host bootstrap
slack-it_bot.csproj     # .NET project file
```

---

## SOP cache

Rather than querying Notion on every request (slow, rate-limited), the bot ships with a pre-built `notion_cache.json` containing all SOP titles, excerpts, categories, URLs, and last-edited timestamps.

On each request, the bot does a cheap Notion API call to check the most recent edit time. If it's newer than the cache, it posts a staleness warning to `#it-escalation` so someone knows to rebuild and redeploy.

To rebuild the cache and deploy simply run the publish script that will rebuild the cache and rebuild the lambda function:

```powershell
./tools/Publish.ps1
```

---

## Channels

| Channel | Purpose |
|---|---|
| `#it-help` | Where users submit IT requests |
| `#it-escalation` | Escalations, SOP gaps, staleness warnings |

---

## Environment variables

| Variable | Description |
|---|---|
| `SLACK_BOT_TOKEN` | Bot OAuth token |
| `SLACK_SIGNING_SECRET` | For request signature verification |
| `GOOGLE_AI_STUDIO_KEY` | Gemini API key |
| `NOTION_SECRET` | Notion integration token |
| `NOTION_DB_ID` | ID of the SOP database |
| `ESCALATION_CHANNEL_ID` | Slack channel ID for `#it-escalation` |
| `HELP_CHANNEL_ID` | Slack channel ID for `#it-help` |

---

## Slack app scopes required

```
app_mentions:read
chat:write
channels:history
groups:history
```

---

## SOP categories

The bot triages into 7 categories mapped to the Notion database:

- Identity & Access (Okta)
- CRM & Sales (HubSpot)
- Project Management (Linear)
- Communication (Slack)
- Google Workspace
- Knowledge & Docs (Notion)
- Starfleet Operations

---

## Escalation logic

The bot escalates to `#it-escalation` when:

- Priority is **High** (user blocked, data loss, security incident)
- No matching SOP was found
- A user replies in-thread expressing frustration or asking for human help

When escalating, it always notifies the user in-thread so they know a human has been looped in.

# Catalog

Catalog is a Rails inventory management application with configurable inventory numbers, typed custom fields and collaborative editing.

## Requirements

- Ruby 4.0.10 (see `.ruby-version`), Bundler and Rails 8.1
- PostgreSQL
- Git

## Local setup (PowerShell)

```powershell
bundle install
$env:PGHOST = "127.0.0.1"
$env:PGPORT = "5433"
$env:PGUSER = "postgres"
$env:PGPASSWORD = Read-Host "Local PostgreSQL password"
$env:PGSSLMODE = "disable"
$env:PGGSSENCMODE = "disable"
bundle exec ruby bin/rails db:create
bundle exec ruby bin/rails db:migrate
bundle exec ruby bin/rails db:seed
bundle exec ruby bin/rails server
```

Adjust `config/database.yml` to your local PostgreSQL installation if the host, port or database names differ. Open `http://localhost:3000`. Use separate development and test databases.

## Tests

```powershell
$env:RAILS_ENV = "test"
bundle exec ruby bin/rails db:migrate
Remove-Item Env:RAILS_ENV
$env:PARALLEL_WORKERS = "1"
bundle exec ruby bin/rails test
```

Never run tests with a production DATABASE_URL.

## Administrator

Register an account, then run the following against the intended environment:

```powershell
$env:EMAIL = Read-Host "Account email"
bundle exec ruby bin/rails admin:grant
```

## Deployment

The application uses PostgreSQL and can be deployed as a Render web service. The build script installs dependencies, precompiles assets, migrates the database and seeds predefined categories. Keep secrets in the deployment environment rather than Git.

| Environment variable | Purpose |
| --- | --- |
| RAILS_ENV | production |
| DATABASE_URL | PostgreSQL connection string |
| RAILS_MASTER_KEY | Rails credentials key |
| SECRET_KEY_BASE | Session signing and encryption secret |
| APP_URL | Public HTTPS origin |
| GOOGLE_CLIENT_ID / GOOGLE_CLIENT_SECRET | Google OAuth |
| GITHUB_CLIENT_ID / GITHUB_CLIENT_SECRET | GitHub OAuth |
| CLOUDINARY_CLOUD_NAME / CLOUDINARY_UPLOAD_PRESET | Direct image uploads |
| PRIVACY_CONTACT_EMAIL | Optional public contact email for privacy requests |

OAuth callback paths: `/auth/google_oauth2/callback` and `/auth/github/callback`. Configure them on the corresponding provider with the public HTTPS origin.

## Account settings and privacy

Users can change their username or delete their account. Account deletion requires the exact word `DELETE` and the current password or a fresh OAuth callback for an already linked identity. Owned inventories are deleted; items and comments in other inventories retain their content but lose the user association. Cloudinary assets are not automatically removed. Public privacy information is available at `/privacy`.

Set a real contact email before public release. The unsigned upload preset should be restricted to appropriate image formats; consider signed uploads for a wider public deployment.

## Search and authentication safeguards

Search uses PostgreSQL full-text indexes. Inventory results include titles, descriptions, tags, active field definitions and discussion text. Item results include inventory numbers and all stored typed values. The tag filter is independent of the item query.

Automatic inventory numbers use up to ten random candidates checked in one query. Explicitly supplied duplicate numbers are rejected.

Password sign-in allows ten requests per minute per client IP; signup allows five per ten minutes. Rate limits are stored in PostgreSQL using hashed client identifiers and atomic counter updates. The counters are shared across application processes and persist across application restarts. These limits do not cover external OAuth providers.

## Security checks

```powershell
bundle exec brakeman -q --no-pager
bundle exec bundler-audit check --update
```

The dependency scan requires internet access and the deployed project's actual Gemfile.lock. Review any warnings before releasing; do not suppress findings without investigating them.

## Continuous integration

GitHub Actions runs on pushes to `main` and pull requests. It checks Ruby and JavaScript syntax, runs Brakeman and Bundler Audit, and executes the Rails test suite against a dedicated PostgreSQL 18 database created for the job. No production credentials are required. The JavaScript syntax check does not audit third-party CDN dependencies.

## Salesforce CRM integration

The profile action **Contact Sales** is available only to the profile owner and administrators. An explicit submission creates a business Account and a linked Contact in the configured Developer Edition org using OAuth 2.0 Client Credentials and REST Composite API (`allOrNone: true`). No Salesforce login is required for Catalog users. The Business Inquiry form accepts a topic and an optional message (up to 2000 characters), stored together in the standard Contact Description field. This is an educational demonstration, not a promise of commercial support. Each successful submission creates a new pair; check Salesforce before retrying an unconfirmed request. Contact details are not stored separately in Catalog, and Salesforce records are not automatically deleted with Catalog accounts. Use synthetic data for demonstrations.

Configure a local External Client App in Salesforce with the `api` scope, enable Client Credentials Flow and select a Run As integration user with API access and create permissions for Account and Contact (including their submitted fields). Set these environment variables on the Rails server, not in source control:

| Variable | Value |
| --- | --- |
| `SALESFORCE_MY_DOMAIN` | HTTPS My Domain origin ending in `.my.salesforce.com` |
| `SALESFORCE_CLIENT_ID` | External Client App consumer key |
| `SALESFORCE_CLIENT_SECRET` | External Client App consumer secret |

See the [Developer Edition signup](https://developer.salesforce.com/signup), [Client Credentials flow](https://help.salesforce.com/s/articleView?id=configure_client_credentials_flow_for_external_client_apps.htm&language=en_US&type=5) and [REST Composite documentation](https://developer.salesforce.com/docs/platform/api-rest/guide/requests-composite.html). The API version is `v65.0`. No additional gem or database migration is required. The integration reuses the PostgreSQL rate limiter (three valid submissions per ten minutes per acting user).

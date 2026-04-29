# Okta Developer Org Setup (Demo)

This is a one-time manual setup done in a browser. Do this **before** demo day.
Budget: ~10 minutes.

The end result: a free Okta tenant with one OIDC app and two groups
(`mcp-admin`, `mcp-analyst`) plus two test users, one per group.

---

## 1. Create a free Okta Developer org

1. Go to [https://developer.okta.com/signup/](https://developer.okta.com/signup/).
2. The signup page shows three cards. Pick the bottom one:
  **"Access the Okta Integrator Free Plan"** -> click **Sign up free**.
  - Do **not** pick *Auth0 Platform* (different product, customer-facing login).
  - Do **not** pick *Okta Platform* — that's a 30-day trial of the paid
  Workforce Identity product and it will expire on you mid-demo.
  - The **Integrator Free Plan** is the classic "Okta Developer org."
  It's free forever and is what every Okta OIDC tutorial (including
  ContextForge's) assumes.
3. Sign up with a work email. Okta sends a verification link and a temporary
  password.
4. Log in. Your tenant URL looks like `https://dev-12345678.okta.com`. Save it
  — you will paste it into `.env` as `SSO_OKTA_ISSUER` later.
5. Switch to the **Admin Dashboard** (top-right -> "Admin").

---

## 2. Create the OIDC application

1. Sidebar: **Applications** -> **Applications** -> **Create App Integration**.
2. Sign-in method: **OIDC - OpenID Connect**. Application type: **Web
  Application**. Click **Next**.
3. General Settings:
  - App integration name: `ContextForge MCP Gateway`
  - Grant type: keep **Authorization Code** checked.
4. Sign-in redirect URIs - add **exactly** this value:
  ```
   http://localhost:4444/auth/sso/callback/okta
  ```
   (No trailing slash. The path segment `okta` must match
   `SSO_OKTA_ENABLED=true` in ContextForge.)
5. Sign-out redirect URIs (optional, but set it so logout works cleanly):
  ```
   http://localhost:4444/admin/login
  ```
6. Controlled access: pick **Allow everyone in your organization to access**
  for the demo. (You can tighten this after the demo.)
7. Click **Save**.
8. On the **General** tab, copy the following and keep them safe:
  - **Client ID** -> goes into `SSO_OKTA_CLIENT_ID`
  - **Client secret** -> goes into `SSO_OKTA_CLIENT_SECRET`
  - **Okta domain** (shown near the top, e.g. `dev-12345678.okta.com`) ->
  prepend `https://` for `SSO_OKTA_ISSUER`.

---

## 3. Add the `groups` claim to the ID token

By default Okta's ID token does not include the user's groups. We need it so
ContextForge can map Okta groups to gateway teams.

1. Still inside the app, open the **Sign On** tab.
2. Scroll to **OpenID Connect ID Token** -> click **Edit**.
3. Groups claim type: **Filter**. Groups claim filter:
  - Name: `groups`
  - Match: **Matches regex**
  - Value: `.`*
4. **Save**.

---

## 4. Create the two demo groups

1. Sidebar: **Directory** -> **Groups** -> **Add group**.
2. Create:
  - Name: `mcp-admin`, description: `MCP demo - full access`.
  - Name: `mcp-analyst`, description: `MCP demo - read only`.

---

## 5. Create the two demo users

1. Sidebar: **Directory** -> **People** -> **Add person**.
2. First user:
  - First/Last name: `Maia Admin`
  - Username/Primary email: `mcp.admin@example.com` (can be any test address
  you control; Okta will email the activation link).
  - Password: **Set by admin** -> pick something simple like `DemoPass!1234`
  and **uncheck** "User must change password on first login" for the demo.
  - Click **Save**. Open the user and go to **Groups** -> assign to
  `mcp-admin`.
3. Second user:
  - First/Last name: `Maia Analyst`
  - Username/Primary email: `mcp.analyst@example.com`
  - Same password policy as above.
  - Assign to `mcp-analyst`.

---

## 6. Assign users (or groups) to the application

1. Open the app (Applications -> your `ContextForge MCP Gateway` app).
2. **Assignments** tab -> **Assign** -> **Assign to Groups**.
3. Assign both `mcp-admin` and `mcp-analyst`.

---

## 7. What you now have (paste into `.env`)

From everything above you should be able to fill these four values:

```
SSO_OKTA_CLIENT_ID=0oaXXXXXXXXXXXXXXXXX
SSO_OKTA_CLIENT_SECRET=XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX
SSO_OKTA_ISSUER=https://dev-12345678.okta.com
# Used later, for Okta group -> gateway team mapping:
# OKTA_GROUP_MAPPING={"mcp-admin":"<admin-team-uuid>","mcp-analyst":"<analyst-team-uuid>"}
```

`OKTA_GROUP_MAPPING` is filled in **after** you create the two teams inside
ContextForge (see the main README, step "Configure RBAC").

---

## 8. Quick sanity check

After the gateway is running with these values, hit:

```
curl -s http://localhost:4444/auth/sso/providers
```

You should see `{"id":"okta","display_name":"Okta", ...}` in the response.
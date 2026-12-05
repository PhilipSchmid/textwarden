# TextWarden in action

Apple Mail, WeChat, and Firefox show how TextWarden works across a few of its [supported apps](../README.md#supported-apps). The drafts are fictional. Click any screenshot to see it at full size.

## Correct a word in place

The spelling popover opens on **reccomend**. Choose **recommend** to replace it in the draft.

<p align="center">
  <a href="screenshots/mail-underline.webp">
    <picture>
      <source media="(max-width: 600px)" srcset="screenshots/mail-underline-mobile.webp">
      <img src="screenshots/mail-underline.webp" width="720" alt="In a Mail draft, the pointer rests on the red underline beneath reccomend. The open popover offers recommend.">
    </picture>
  </a>
</p>

## The floating pill

The pill is optional. Its top control opens grammar, the middle opens style suggestions, and the pencil opens AI Compose.

<p align="center">
  <a href="screenshots/floating-pill.webp">
    <picture>
      <source media="(max-width: 600px)" srcset="screenshots/floating-pill-mobile.webp">
      <img src="screenshots/floating-pill.webp" width="720" alt="The optional pill has three controls, from top to bottom: grammar, style suggestions, and AI Compose.">
    </picture>
  </a>
</p>

### Grammar in Mail

Hover over the red grammar count to see the mistake in its sentence.

<p align="center">
  <a href="screenshots/mail-grammar.webp">
    <picture>
      <source media="(max-width: 600px)" srcset="screenshots/mail-grammar-mobile.webp">
      <img src="screenshots/mail-grammar.webp" width="720" alt="The top of the pill is tinted red while the spelling panel shows the Mail sentence and offers recommend.">
    </picture>
  </a>
</p>

### Style in Mail

Open the purple count to see the proposed wording. Accept the edit, reject it, or ask for another suggestion.

<p align="center">
  <a href="screenshots/mail-style.webp">
    <picture>
      <source media="(max-width: 600px)" srcset="screenshots/mail-style-mobile.webp">
      <img src="screenshots/mail-style.webp" width="720" alt="The purple count opens a proposed edit to a Mail draft with Accept, Reject, and Retry controls.">
    </picture>
  </a>
</p>

### Grammar in WeChat

While you’re writing a WeChat message about Saturday’s train tickets, TextWarden underlines **have** and suggests **has**. It also checks chat drafts in WhatsApp, Telegram, and Apple Messages.

<p align="center">
  <a href="screenshots/wechat-agreement.webp">
    <picture>
      <source media="(max-width: 600px)" srcset="screenshots/wechat-agreement-mobile.webp">
      <img src="screenshots/wechat-agreement.webp" width="720" alt="A WeChat draft reads “She have our train tickets for Saturday.” TextWarden underlines have and suggests has.">
    </picture>
  </a>
</p>

## Writing in Firefox

The newsletter has three spelling findings. For **tril**, TextWarden offers **trio**, **trail**, and **trim**. Here, **trail** fits the route description.

<p align="center">
  <a href="screenshots/firefox-underline.webp">
    <picture>
      <source media="(max-width: 600px)" srcset="screenshots/firefox-underline-mobile.webp">
      <img src="screenshots/firefox-underline.webp" width="720" alt="A full Firefox window with three marked words in a newsletter draft. The open popover offers trio, trail, and trim for tril.">
    </picture>
  </a>
</p>

### Extension controls

Open the toolbar feather to check the connection to the Mac app, toggle underlines, or pause checking for the site.

<p align="center">
  <a href="screenshots/firefox-toolbar.webp">
    <picture>
      <source media="(max-width: 600px)" srcset="screenshots/firefox-toolbar-mobile.webp">
      <img src="screenshots/firefox-toolbar.webp" width="720" alt="The Firefox toolbar feather and its open popup, with a connection to the Mac app, page checking, underline visibility, and site pause controls.">
    </picture>
  </a>
</p>

### Compose in Firefox

Click the pill’s pencil, describe what you want to write, and choose **Generate**. Review the result before inserting it into the editor.

<p align="center">
  <a href="screenshots/firefox-compose.webp">
    <picture>
      <source media="(max-width: 600px)" srcset="screenshots/firefox-compose-mobile.webp">
      <img src="screenshots/firefox-compose.webp" width="720" alt="AI Compose opened from the Firefox pill. The instruction asks for a ridge-walk invitation and the result includes the north gate meeting point.">
    </picture>
  </a>
</p>

## Quick Rewrite

With style checking enabled, select the passage in your app and press **Option–Shift–R** (⌥⇧R by default). The Concise style shortens this picnic invitation. Compare the two versions, then choose **Apply** to replace the selection or **Cancel** to keep it.

<p align="center">
  <a href="screenshots/quick-rewrite.webp">
    <picture>
      <source media="(max-width: 600px)" srcset="screenshots/quick-rewrite-mobile.webp">
      <img src="screenshots/quick-rewrite.webp" width="720" alt="Quick Rewrite shortens a picnic invitation to two sentences: rain moves the picnic indoors, and each guest must bring a chair.">
    </picture>
  </a>
</p>

## General settings

Open **Settings → General** to check whether TextWarden is active, review Accessibility permission, or enable launch at login. To find a control on another page, press **⌘F**, type its name, and press **Return**. The Back arrow takes you back to the results.

<p align="center">
  <a href="screenshots/settings-general-full.webp">
    <picture>
      <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="screenshots/settings-general-dark-mobile.webp">
      <source media="(prefers-color-scheme: dark)" srcset="screenshots/settings-general-dark.webp">
      <source media="(max-width: 600px)" srcset="screenshots/settings-general-mobile.webp">
      <img src="screenshots/settings-general.webp" width="720" alt="General settings showing TextWarden status, launch at login, and the link to Accessibility settings.">
    </picture>
  </a><br>
  <em>Full size in <a href="screenshots/settings-general-full.webp">Light</a> · <a href="screenshots/settings-general-dark-full.webp">Dark</a>.</em>
</p>

## Set up a local LanguageTool server

In **Settings → Grammar**, choose **LanguageTool**. Click **Set up a local server** to expand the instructions, then **Copy commands** to take the Homebrew commands to Terminal. Once the server is running, choose **Test Connection**.

<p align="center">
  <a href="screenshots/settings-languagetool.webp">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="screenshots/settings-languagetool-dark.webp">
      <img src="screenshots/settings-languagetool.webp" width="680" alt="LanguageTool server settings with the localhost address, Test Connection, and the expanded setup instructions with Copy commands.">
    </picture>
  </a><br>
  <em>Full size in <a href="screenshots/settings-languagetool.webp">Light</a> · <a href="screenshots/settings-languagetool-dark.webp">Dark</a>.</em>
</p>

[Back to the README](../README.md)

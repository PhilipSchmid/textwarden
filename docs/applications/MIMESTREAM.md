# TextWarden for Mimestream on macOS

TextWarden checks the subject and editable message body in Mimestream compose
windows. The integration uses bundle identifier `com.mimestream.Mimestream`.
Tested with Mimestream 1.10.8 on macOS 27.3.

The subject exposes a native text field. The body is a WebKit text area that
can report focus on an enclosing group. TextWarden searches the focused
group for the editor and verifies that the field belongs to a compose window.
Suggestions stay in the indicator when TextWarden cannot locate usable bounds.

The integration recognizes the subject identifier exposed by Mimestream 1.10.8.
If a Mimestream update changes that identifier, TextWarden needs an updated
compose-field matcher. Quoted text can be checked if Mimestream includes it in
the editable body.

## Manual check

1. Open an unsent draft with no recipients. Enter `We will recieve it.` in the
   subject. Focus the field and check for one suggestion.
2. Paste the sample below into the body. Check that each misspelling has its
   own suggestion and underline, and that the subject underline clears.
3. Apply the correction to the second occurrence. The first stays misspelled
   and the emoji stays intact. Undo the correction and check that both
   suggestions return.
4. Switch focus between the subject, body, and recipient field. The recipient
   field should have no suggestions. Scroll a longer draft and check that
   underlines follow visible text. Clear the body and check that its
   suggestions disappear.

```text
We will recieve it. 👩🏽‍💻 We will recieve it.
```

See [MimestreamContentParser.swift](../../Sources/ContentParsers/MimestreamContentParser.swift)
for compose-field identification and [AppRegistry.swift](../../Sources/AppConfiguration/AppRegistry.swift)
for positioning and replacement settings.

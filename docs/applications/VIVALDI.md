# Vivaldi

Vivaldi (`com.vivaldi.Vivaldi`) uses TextWarden’s Chromium extension for grammar underlines and direct corrections in plain text fields and simple rich-text editors. Without the extension, you can opt into the native floating indicator and copy a suggestion. Complex web editors such as Google Docs are unsupported.

In **Settings → Browser Extensions**, choose **Install Extension…** beside Vivaldi, then **Open Vivaldi Extensions**. Enable **Developer mode**, choose **Load unpacked**, and use **Open Extension Folder** in TextWarden to locate the bundled folder. Open the TextWarden toolbar menu on the page you want to check.

## Check a correction

Tested with Vivaldi 8.3.4191.52 on macOS 27.2.1 using Harper. In both editors on the [local browser test page](../../BrowserExtension/README.md#development-and-distribution), click the underline in “We has reviewed the report,” choose **have**, and press **⌘Z**. The editor should show “We have reviewed the report” and then restore the original text.

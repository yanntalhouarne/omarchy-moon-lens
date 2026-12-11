import QtQuick

// Safe plain-text wrapper: never interprets untrusted host/app strings as HTML/Qt rich text.
Text {
  textFormat: Text.PlainText
}

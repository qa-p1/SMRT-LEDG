import 'package:flutter/material.dart' as m;

import '../../core/l10n/tr.dart';

export 'package:flutter/material.dart' hide Text, InputDecoration, IconButton, PopupMenuButton, Tooltip, NavigationDestination, TextFormField;
export '../../core/l10n/tr.dart';

// Flutter's widgets, showing their texts in the language of the app. Every page imports this file in
// place of Flutter's, so a new text needs nothing but an entry in assets/l10n.

/// For what people typed themselves, such as names, and for words that must stay exactly as they are.
typedef PlainText = m.Text;

class Text extends m.Text {
  const Text(String super.data, {
    super.key,
    super.style,
    super.strutStyle,
    super.textAlign,
    super.textDirection,
    super.locale,
    super.softWrap,
    super.overflow,
    super.textScaler,
    super.maxLines,
    super.semanticsLabel,
    super.semanticsIdentifier,
    super.textWidthBasis,
    super.textHeightBehavior,
    super.hyphens,
    super.selectionColor,
  });

  @override
  String? get data => trN(super.data);
}

class InputDecoration extends m.InputDecoration {
  const InputDecoration({
    super.icon,
    super.iconColor,
    super.label,
    super.labelText,
    super.labelStyle,
    super.floatingLabelStyle,
    super.helper,
    super.helperText,
    super.helperStyle,
    super.helperMaxLines,
    super.hintText,
    super.hint,
    super.hintStyle,
    super.hintTextDirection,
    super.hintMaxLines,
    super.hintFadeDuration,
    super.maintainHintSize,
    super.maintainLabelSize,
    super.error,
    super.errorText,
    super.errorStyle,
    super.errorMaxLines,
    super.floatingLabelBehavior,
    super.floatingLabelAlignment,
    super.isCollapsed,
    super.isDense,
    super.contentPadding,
    super.prefixIcon,
    super.prefixIconConstraints,
    super.prefix,
    super.prefixText,
    super.prefixStyle,
    super.prefixIconColor,
    super.suffixIcon,
    super.suffix,
    super.suffixText,
    super.suffixStyle,
    super.suffixIconColor,
    super.suffixIconConstraints,
    super.counter,
    super.counterText,
    super.counterStyle,
    super.filled,
    super.fillColor,
    super.focusColor,
    super.hoverColor,
    super.errorBorder,
    super.focusedBorder,
    super.focusedErrorBorder,
    super.disabledBorder,
    super.enabledBorder,
    super.border,
    super.enabled,
    super.semanticCounterText,
    super.alignLabelWithHint,
    super.constraints,
    super.visualDensity,
  });

  @override
  String? get labelText => trN(super.labelText);

  @override
  String? get helperText => trN(super.helperText);

  @override
  String? get hintText => trN(super.hintText);

  @override
  String? get errorText => trN(super.errorText);

  @override
  String? get prefixText => trN(super.prefixText);

  @override
  String? get suffixText => trN(super.suffixText);
}

class IconButton extends m.IconButton {
  const IconButton({
    super.key,
    super.iconSize,
    super.visualDensity,
    super.padding,
    super.alignment,
    super.splashRadius,
    super.color,
    super.focusColor,
    super.hoverColor,
    super.highlightColor,
    super.splashColor,
    super.disabledColor,
    required super.onPressed,
    super.onHover,
    super.onLongPress,
    super.mouseCursor,
    super.focusNode,
    super.autofocus,
    super.tooltip,
    super.enableFeedback,
    super.constraints,
    super.style,
    super.isSelected,
    super.selectedIcon,
    super.statesController,
    required super.icon,
  });

  @override
  String? get tooltip => trN(super.tooltip);
}

class PopupMenuButton<T> extends m.PopupMenuButton<T> {
  const PopupMenuButton({
    super.key,
    required super.itemBuilder,
    super.initialValue,
    super.onOpened,
    super.onSelected,
    super.onCanceled,
    super.tooltip,
    super.elevation,
    super.shadowColor,
    super.surfaceTintColor,
    super.padding,
    super.menuPadding,
    super.child,
    super.borderRadius,
    super.splashRadius,
    super.icon,
    super.iconSize,
    super.offset,
    super.enabled,
    super.shape,
    super.color,
    super.iconColor,
    super.enableFeedback,
    super.constraints,
    super.position,
    super.clipBehavior,
    super.useRootNavigator,
    super.popUpAnimationStyle,
    super.routeSettings,
    super.style,
    super.requestFocus,
  });

  @override
  String? get tooltip => trN(super.tooltip);
}

class Tooltip extends m.Tooltip {
  const Tooltip({
    super.key,
    super.message,
    super.richMessage,
    super.constraints,
    super.padding,
    super.margin,
    super.verticalOffset,
    super.preferBelow,
    super.excludeFromSemantics,
    super.decoration,
    super.textStyle,
    super.textAlign,
    super.waitDuration,
    super.showDuration,
    super.exitDuration,
    super.enableTapToDismiss,
    super.triggerMode,
    super.enableFeedback,
    super.onTriggered,
    super.mouseCursor,
    super.ignorePointer,
    super.positionDelegate,
    super.child,
  });

  @override
  String? get message => trN(super.message);
}

class NavigationDestination extends m.NavigationDestination {
  const NavigationDestination({
    super.key,
    required super.icon,
    super.selectedIcon,
    required super.label,
    super.tooltip,
    super.enabled,
  });

  @override
  String get label => tr(super.label);
}

/// Also shows what the validator says in the language of the app.
class TextFormField extends m.TextFormField {
  TextFormField({
    super.key,
    super.controller,
    super.initialValue,
    super.decoration,
    super.keyboardType,
    super.textInputAction,
    super.textCapitalization,
    super.autofocus,
    super.obscureText,
    super.maxLines,
    super.minLines,
    super.maxLength,
    super.style,
    super.autofillHints,
    super.inputFormatters,
    super.enabled,
    super.readOnly,
    super.focusNode,
    super.onChanged,
    super.onFieldSubmitted,
    super.autovalidateMode,
    super.autocorrect,
    super.enableSuggestions,
    m.FormFieldValidator<String>? validator,
  }) : super(validator: validator == null ? null : (value) => trN(validator(value)));
}


var idRegexp = /^(\d+)_(\d+_)?([a-z_]+)$/;

function initPrimeUI(context) {

    //context.fieldsPerPage = 5;
    context.fieldsPerRow = 1;


    context.init = true;
    context.checkForm = null;

    context.cs = new CommentStripper();

    $('#messages').puimessages();

    $("#inquiries").puidatagrid({
        header: context.inquiriesGridHeader,
        paginator: {
            rows: context.fieldsPerPage,
            page: +context.inquiryPage
        },
        lazy: true,
        columns: 1,
        datasource: function(callback, ui, updateUi) {
            _saveEnteredData(context,this,callback,ui,updateUi);

        },
        content: function(value) {
            context.inquiryStatusVar.i += 1;
            context.inquiryStatusVar.first = (context.inquiryStatusVar.i == 1);
            context.inquiryStatusVar.last = (context.inquiryStatusVar.i == context.inquiryStatusVar.rows);
            if (value._posted) {
                context.inquiryStatusVar.posted += 1;
            }
            context.inquiryStatusVar.toPost = context.inquiryStatusVar.i - context.inquiryStatusVar.posted;
            var jsValueExpression = context.cs.strip(value.inquiry.jsValueExpression);

            value.hasJsVar = value.inquiry.jsVariableName != null && value.inquiry.jsVariableName.length > 0;
            value.hasJsValueExpression = jsValueExpression != null && jsValueExpression.length > 0;

            if (context.inquiryStatusVar.first) {
                context.inquiryStatusVar.category = value.inquiry.category;
                context.inquiryStatusVar.categoryLocalized = value.inquiry.categoryLocalized || value.inquiry.category;
            }
            var content = [];
            var categoryPanel = _addInquiryField(context,value);
            if (categoryPanel != null) {
                content.push(categoryPanel);
            }
            if (context.inquiryStatusVar.last) {
                content.push(_createInquiryCategory(context));
            }
            return content.length > 0 ? content : null;
        },
        initContent: function(content) {
            while(context.inquiryStatusVar.fieldsToInit.length > 0) {
                var inquiryField = context.inquiryStatusVar.fieldsToInit.shift();
                _initInquiryField(context,inquiryField.value,inquiryField.content);
            }
            // Datagrid calls initContent per item; only re-guard after the last
            // field so earlier inputs keep their autofill unlock handler.
            if (context.inquiryStatusVar.last && typeof disableBrowserAutofill === 'function') {
                disableBrowserAutofill(null, true);
            }
        }
    });

    $('#incomplete_dlg').puidialog({
        draggable: false,
        resizable: false,
        width: 'auto',
        modal: true,
        closeOnEscape: false,
        closable: false,
        minimizable: false,
        maximizable: false,

        buttons: [{
                text: context.yesBtnLabel,
                icon: 'fa-check',
                click: function() {
                    $('#incomplete_dlg').puidialog('hide');
                    context.checkForm = false;
                    //$('#form').append($("<input>").attr("type", "hidden").attr("name", "done").val("1"));
                    $('#form').submit();
                }
            },
            {
                text: context.noBtnLabel,
                icon: 'fa-close',
                click: function() {
                    $('#incomplete_dlg').puidialog('hide');
                }
            }
        ]
    });

    $('#form').submit(function() {
        return _sanitizeForm(context);
    });
    _updateInquiryPbar(context);
    $('#inquiryform_blank_btn').puibutton({
        icon: 'fa-file-pdf-o',
        click: function(event) {
            showWaitDlg();
            window.open(context.uriBase + '/inquiry/pdf?blank=1', '_blank');
            hideWaitDlg();
        }
    });
    $('#prev_btn').puibutton({
        icon: 'fa-angle-left'

    });
    $('#done_btn').puibutton({
        icon: 'fa-angle-double-right',
        iconPos: 'right',
        click: function(event) {
            context.checkForm = true;
        }        
    });
    $('#save_next_btn').puibutton({
        icon: 'fa-angle-right',
        iconPos: 'right',
        click: function(event) {
            context.checkForm = true;
        }
    });
}

function _addInquiryField(context,value) {
    var content = null;
    if (context.inquiryStatusVar.category != value.inquiry.category) {
        content = _createInquiryCategory(context);
        context.inquiryStatusVar.category = value.inquiry.category;
        context.inquiryStatusVar.categoryLocalized = value.inquiry.categoryLocalized || value.inquiry.category;
        context.inquiryStatusVar.categoryFields = [];
    }
    var field = { content: _createInquiryField(context,value), value: value };
    context.inquiryStatusVar.categoryFields.push(field);

    return content;
}

function _createInquiryCategory(context) {
    var content = $('<div></div>').puipanel({
        title: context.inquiryStatusVar.categoryLocalized || context.inquiryStatusVar.category
    });
    var grid = $('<div class="ui-datagrid-content ui-datagrid-col-' + context.fieldsPerRow + '"></div>');
    content.append(grid);
    for (var i = 0; i < context.inquiryStatusVar.categoryFields.length; i++) {
        grid.append(context.inquiryStatusVar.categoryFields[i].content);
        context.inquiryStatusVar.fieldsToInit.push(context.inquiryStatusVar.categoryFields[i]);

    }
    return content;
}

function _createInquiryField(context,value) {
    var content = $('<div class="ctsms-form-entry"/>');

    var grid = $('<div class="ui-grid"/>');
    var fieldSet = $('<fieldset/>').append($('<legend/>').append(document.createTextNode(value.inquiry.position + '. ' + value.inquiry.field.name))).append(grid).puifieldset({
        toggleable: true
    });
    content.append(fieldSet);

    if (value.inquiry.field.topComment != null && value.inquiry.field.topComment.length > 0) {
        var topComment = $('<pre class="ui-widget ctsms-multilinetext">');
        topComment.append(document.createTextNode(value.inquiry.field.topComment));
        grid.append($('<div class="ui-grid-col-12 ctsms-inputfield-comment-row"/>').append(topComment));
    }

    // like ctsms, the image of a field type other than sketch is a display-only illustration (for a sketch it is the drawing canvas):
    if (value.inquiry.field.hasImage && value.inquiry.field.fieldType.type != 'SKETCH') {
        var illustration = $('<img class="ctsms-inputfield-illustration"/>').attr({
            src: context.ctsmsBaseUri + 'inputfieldimage?inputfieldid=' + value.inquiry.field.id,
            alt: ''
        });
        grid.append($('<div class="ui-grid-col-12 ctsms-inputfield-illustration-row"/>').append(illustration));
    }

    var tied = isTiedFieldRow(value.inquiry.field.fieldType.type) ? '-tied' : '';
    // like ctsms, a select matrix spans the full width below its label
    var selectMatrix = _isSelectMatrix(value.inquiry.field.fieldType.type);
    var row = $('<div class="ui-grid-row ctsms-field-row' + tied + '"/>').appendTo(grid);
    row.append($('<div class="' + (selectMatrix ? 'ui-grid-col-12 ctsms-field-label-full' : 'ui-grid-col-4 ctsms-field-label' + tied) + '"/>').append($('<label class="ctsms-align-top' + (value.inquiry.optional ? '' : ' ctsms-required') + '"/>').append(
        document.createTextNode((value.inquiry.title != null && value.inquiry.title.length > 0) ? value.inquiry.title : (value.inquiry.field.title != null ? value.inquiry.field.title : '')))));
    var inputContent = $('<div class="ui-grid-col-8 ctsms-field-input' + tied + '"/>');
    if (!selectMatrix) {
        row.append(inputContent);
    }

    switch (value.inquiry.field.fieldType.type) {
        case 'SINGLE_LINE_TEXT':

            inputContent.append(_createSingleLineText(context,value));
            break;
        case 'MULTI_LINE_TEXT':

            inputContent.append(_createMultiLineText(context,value));
            break;
        case 'AUTOCOMPLETE':
            inputContent.append(_createAutocomplete(context,value));
            break;
        case 'DATE':

            inputContent.append(_createDatePicker(context,value));
            break;
        case 'TIME':

            inputContent.append(_createTimePicker(context,value));
            break;
        case 'TIMESTAMP':


            inputContent.append(_createDateTimePicker(context,value));
            break;
        case 'CHECKBOX':

            inputContent.append(_createCheckbox(context,value));
            break;
        case 'SELECT_ONE_DROPDOWN':

            inputContent.append(_createSelectOneDropdown(context,value));
            break;
        case 'SELECT_ONE_RADIO_H':
            inputContent.append(_createSelectOneRadio(context,value,false));
            break;
        case 'SELECT_ONE_RADIO_V':
            inputContent.append(_createSelectOneRadio(context,value,true));
            break;
        case 'SELECT_MANY_H':
            inputContent.append(_createSelectMany(context,value,false));
            break;
        case 'SELECT_MANY_V':
            inputContent.append(_createSelectMany(context,value,true));
            break;
        case 'SELECT_MATRIX_ONE':
        case 'SELECT_MATRIX_MANY':
            $('<div class="ui-grid-row"/>').append($('<div class="ui-grid-col-12"/>').append(_createSelectMatrix(context,value))).appendTo(grid);
            break;
        case 'SKETCH':
            inputContent.append(_createSketchpad(context,value));
            break;
        case 'FILE':
            var fileInput = _createFileInput(context,value);
            inputContent.append(fileInput.input);
            // like ctsms, the upload panel spans the full width below the label
            $('<div class="ui-grid-row"/>').append($('<div class="ui-grid-col-12 ctsms-input-file-panel"/>').append(fileInput.panel)).appendTo(grid);
            break;
        case 'INTEGER':
            inputContent.append(_createSpinner(context,value));
            break;
        case 'FLOAT':
            inputContent.append(_createDecimal(context,value));
            break;
        default:
            break;
    }

    var messageId = value.inquiry.id + '_message';
    grid.append($('<div class="ui-grid-col-12"><div id="' + messageId + '" /></div>'));

	if (value.hasJsVar) {
        var fieldOutput = $('<div id="' + _getOutputId(value) + '"' + (value.inquiry.disabled ? ' class="ctsms-inputfield-output-disabled"' : '') + '>');
        grid.append($('<div class="ui-grid-col-12 ctsms-inputfield-output-row"/>').append(fieldOutput));
    }

    if (value.inquiry.field.bottomComment != null && value.inquiry.field.bottomComment.length > 0) {
        var bottomComment = $('<pre class="ui-widget ctsms-multilinetext">');
        bottomComment.append(document.createTextNode(value.inquiry.field.bottomComment));
        grid.append($('<div class="ui-grid-col-12 ctsms-inputfield-comment-row"/>').append(bottomComment));
    }

    if (value.inquiry.comment != null && value.inquiry.comment.length > 0) {
        var comment = $('<pre class="ui-widget ctsms-multilinetext">');
        comment.append(document.createTextNode(value.inquiry.comment));
        grid.append($('<div class="ui-grid-col-12 ctsms-inputfield-comment-row"/>').append(comment));
    }

    if (value.hasJsValueExpression && !value.inquiry.disabled && value.inquiry.field.fieldType.type != 'FILE') {
        var applyBtnId = value.inquiry.id + '_apply_button';
        var applyBtn = $('<button type="button" id="' + applyBtnId + '">' + context.applyCalculatedValueBtnLabel + '</button>').puibutton({
            icon: 'fa-reply'
        });
        grid.append($('<div class="ui-grid-col-12" style="text-align:right;"/>').append(applyBtn));
    }

    return content;

}

function isTiedFieldRow(fieldType) {
    switch (fieldType) {
        case 'SINGLE_LINE_TEXT':
            return false;
        case 'MULTI_LINE_TEXT':
            return false;
        case 'AUTOCOMPLETE':
            return false;
        case 'DATE':
            return true;
        case 'TIME':
            return true;
        case 'TIMESTAMP':
            return false;
        case 'CHECKBOX':
            return true;
        case 'SELECT_ONE_DROPDOWN':
            return false;
        case 'SELECT_ONE_RADIO_H':
            return false;
        case 'SELECT_ONE_RADIO_V':
            return false;
        case 'SELECT_MANY_H':
            return false;
        case 'SELECT_MANY_V':
            return false;
        case 'SELECT_MATRIX_ONE':
            return false;
        case 'SELECT_MATRIX_MANY':
            return false;
        case 'SKETCH':
            return false;
        case 'FILE':
            return false;
        case 'INTEGER':
            return true;
        case 'FLOAT':
            return true;
        default:
            break;
    }
    return true;
    
}

function _initInquiryField(context,value,content) {

    var applyBtnId = value.inquiry.id + '_apply_button';

    switch (value.inquiry.field.fieldType.type) {
        case 'SINGLE_LINE_TEXT':

            _initSingleLineText(context,value,content);
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.singleLineTextApplyCalculatedValue(value);
            });
            break;
        case 'MULTI_LINE_TEXT':
            _initMultiLineText(context,value,content);
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.multiLineTextApplyCalculatedValue(value);
            });
            break;
        case 'AUTOCOMPLETE':
            _initAutocomplete(context,value,content);
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.autoCompleteApplyCalculatedValue(value);
            });
            break;
        case 'DATE':
            _initDatePicker(context,value,content);
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.dateApplyCalculatedValue(value);
            });
            break;
        case 'TIME':
            _initTimePicker(context,value,content);
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.timeApplyCalculatedValue(value);
            });
            break;
        case 'TIMESTAMP':
            _initDateTimePicker(context,value,content);
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.timestampApplyCalculatedValue(value);
            });
            break;
        case 'CHECKBOX':
            _initCheckbox(context,value,content);
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.checkBoxApplyCalculatedValue(value);
            });
            break;
        case 'SELECT_ONE_DROPDOWN':
            _initSelectOneDropdown(context,value,content);
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.selectOneDropdownApplyCalculatedValue(value);
            });
            break;
        case 'SELECT_ONE_RADIO_H':
        case 'SELECT_ONE_RADIO_V':
            _initSelectOneRadio(context,value,content);
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.selectOneRadioApplyCalculatedValue(value);
            });
            break;
        case 'SELECT_MANY_H':
        case 'SELECT_MANY_V':
            _initSelectMany(context,value,content);
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.selectManyApplyCalculatedValue(value);
            });
            break;
        case 'SELECT_MATRIX_ONE':
        case 'SELECT_MATRIX_MANY':
            _initSelectMatrix(context,value,content);
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.selectMatrixApplyCalculatedValue(value);
            });
            break;
        case 'SKETCH':
            var sketchpad = _initSketchpad(context,value,content);
            window[INPUT_FIELD_WIDGET_VAR_PREFIX + value.inquiry.id] = sketchpad;
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.sketchApplyCalculatedValue(value,sketchpad);
            });
            break;
        case 'FILE':
            // file values are never calculated, so there is no apply button
            _initFileInput(context,value,content);
            break;
        case 'INTEGER':
            _initSpinner(context,value,content);
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.integerApplyCalculatedValue(value);
            });
            break;
        case 'FLOAT':
            _initDecimal(context,value,content);
            $('#' + applyBtnId).on('click', function(event) {
                FieldCalculation.floatApplyCalculatedValue(value);
            });
            break;
        default:
            break;
    }

    var messageId = value.inquiry.id + '_message';
    $('#' + messageId).puimessages();

}

function _createDatePicker(context,value) {
    var datePickerName = 'date_' + value.inquiry.id;
    var datePickerId = value.inquiry.id + '_date_picker';
    var datePickerHiddenId = value.inquiry.id + '_date_picker_hidden';
    var datePickerHidden = $('<input type="hidden" name="' + datePickerName + '" id="' + datePickerHiddenId + '" value="' + (value.dateValue != null ? value.dateValue : '') + '"' + (!value.inquiry.disabled ? ' disabled' : '') + '/>');
    var datePicker = $('<input type="text" class="ctsms-control-date" name="' + datePickerName + '" id="' + datePickerId + '" value="' + (value.dateValue != null ? value.dateValue : '') + '"/>').puidatepicker({

    });

    return [ datePickerHidden, datePicker ];
}
function _initDatePicker(context,value, content) {
    var datePickerId = value.inquiry.id + '_date_picker';
    if (value.inquiry.disabled) {
        $('#' + datePickerId).puidatepicker('disable');
    } else if (value.hasJsVar) {
        $('#' + datePickerId).on('change', function(event) {
            FieldCalculation.dateOnChange(value);
        }).on('keyup', function(event) {
            FieldCalculation.dateOnChange(value);
        });
    }
    $('#' + datePickerId).puitooltip({
        my: 'left bottom',
        at: 'left top',
        content: _getTooltipText(context,value)
    });
}

function setDatePickerVal(inquiryId,date) {

    var elem = $('#' + inquiryId + '_date_picker');
    _setPickerDate(elem,date);
}

function getDatePickerVal(inquiryId) {

    var elem = $('#' + inquiryId + '_date_picker');
    return elem.puidatepicker('getDate');
}

function _setPickerDate(elem,date) {
    if (date != null) {
        if($.type(date) === "string") {
            date = dateIsoToUi(date);
        }
        elem.puidatepicker('setDate', date);
    } else {
        elem.puidatepicker('setDate', null);
    }
}

function _createTimePicker(context,value) {
    var timePickerName = 'time_' + value.inquiry.id;
    var timePickerId = value.inquiry.id + '_time_picker';
    var timePickerHiddenId = value.inquiry.id + '_time_picker_hidden';
    var timePickerHidden = $('<input type="hidden" name="' + timePickerName + '" id="' + timePickerHiddenId + '" value="' + (value.timeValue != null ? value.timeValue : '') + '"' + (!value.inquiry.disabled ? ' disabled' : '') + '/>');
    var timePicker = $('<input type="text" class="ctsms-control-time" name="' + timePickerName + '" id="' + timePickerId + '" value="' + (value.timeValue != null ? value.timeValue : '') + '"/>').puitimepicker({

    });

    return [ timePickerHidden, timePicker ];
}
function _initTimePicker(context,value,content) {
    var timePickerId = value.inquiry.id + '_time_picker';
    if (value.inquiry.disabled) {
        $('#' + timePickerId).puitimepicker('disable');
    } else if (value.hasJsVar) {
        $('#' + timePickerId).on('change', function(event) {
            FieldCalculation.timeOnChange(value);
        }).on('keyup', function(event) {
            FieldCalculation.timeOnChange(value);
        });
    }
    $('#' + timePickerId).puitooltip({
        my: 'left bottom',
        at: 'left top',
        content: _getTooltipText(context,value)
    });
}

function setTimePickerVal(inquiryId,time) {

    var elem = $('#' + inquiryId + '_time_picker');
    _setPickerTime(elem,time);
}

function getTimePickerVal(inquiryId) {

    var elem = $('#' + inquiryId + '_time_picker');
    return elem.puitimepicker('getTime');
}

function _setPickerTime(elem,time) {
    if (time != null) {
        if($.type(time) === "string" && time.length > 0) {
            time = timeIsoToUi(time);
        }
        elem.puitimepicker('setTime', time);
    } else {
        elem.puitimepicker('setTime', null);
    }
}

function _createDateTimePicker(context,value) {
    var datePickerName = 'timestampdate_' + value.inquiry.id;
    var datePickerId = value.inquiry.id + '_timestampdate_picker';
    var datePickerHiddenId = value.inquiry.id + '_timestampdate_picker_hidden';
    var datePickerHidden = $('<input type="hidden" name="' + datePickerName + '" id="' + datePickerHiddenId + '" value="' + (value.timestampdateValue != null ? value.timestampdateValue : '') + '"' + (!value.inquiry.disabled ? ' disabled' : '') + '/>');
    var datePicker = $('<input type="text" class="ctsms-control-date" name="' + datePickerName + '" id="' + datePickerId + '" value="' + (value.timestampdateValue != null ? value.timestampdateValue : '') + '"/>').puidatepicker({

    });

    var timePickerName = 'timestamptime_' + value.inquiry.id;
    var timePickerId = value.inquiry.id + '_timestamptime_picker';
    var timePickerHiddenId = value.inquiry.id + '_timestamptime_picker_hidden';
    var timePickerHidden = $('<input type="hidden" name="' + timePickerName + '" id="' + timePickerHiddenId + '" value="' + (value.timestamptimeValue != null ? value.timestamptimeValue : '') + '"' + (!value.inquiry.disabled ? ' disabled' : '') + '/>');
    var timePicker = $('<input type="text" class="ctsms-control-time" name="' + timePickerName + '" id="' + timePickerId + '" value="' + (value.timestamptimeValue != null ? value.timestamptimeValue : '') + '"/>').puitimepicker({

    });

    return [ datePickerHidden, datePicker, timePickerHidden, timePicker ];
}
function _initDateTimePicker(context,value,content) {
    var datePickerId = value.inquiry.id + '_timestampdate_picker';
    if (value.inquiry.disabled) {
        $('#' + datePickerId).puidatepicker('disable');
    } else if (value.hasJsVar) {
        $('#' + datePickerId).on('change', function(event) {
            FieldCalculation.timestampOnChange(value);
        }).on('keyup', function(event) {
            FieldCalculation.timestampOnChange(value);
        });
    }
    $('#' + datePickerId).puitooltip({
        my: 'left bottom',
        at: 'left top',
        content: _getTooltipText(context,value)
    });
    var timePickerId = value.inquiry.id + '_timestamptime_picker';
    if (value.inquiry.disabled) {
        $('#' + timePickerId).puitimepicker('disable');
    } else if (value.hasJsVar) {
        $('#' + timePickerId).on('change', function(event) {
            FieldCalculation.timestampOnChange(value);
        }).on('keyup', function(event) {
            FieldCalculation.timestampOnChange(value);
        });
    }
}

function setDateTimePickerVal(inquiryId,datetime) {

    var elem = $('#' + inquiryId + '_timestampdate_picker');
    _setPickerDate(elem,datetime);

    elem = $('#' + inquiryId + '_timestamptime_picker');
    _setPickerTime(elem,datetime);
}

function getDateTimePickerVal(inquiryId) {

    var elem = $('#' + inquiryId + '_timestampdate_picker');
    var date = elem.puidatepicker('getDate');
    if (date != null) {
        elem = $('#' + inquiryId + '_timestamptime_picker');
        var time = elem.puitimepicker('getTime');
        if (time != null) {
            return new Date(date.getFullYear(), date.getMonth(), date.getDate(), time.getHours(), time.getMinutes(), 0);
        }
    }
    return null;
}

function _createSingleLineText(context,value) {
    var singleLineTextName = 'text_' + value.inquiry.id;
    var singleLineTextId = value.inquiry.id + '_single_line_text';
    var singleLineTextHiddenId = value.inquiry.id + '_single_line_text_hidden';
    var singleLineTextHidden = $('<input>', {
        "type": "hidden",
        "name": singleLineTextName,
        "id": singleLineTextHiddenId,
        "disabled": !value.inquiry.disabled,
        "value": (value.textValue != null ? value.textValue : '')
    });

    var singleLineText = $('<input>', {
        "type": "text",
        "class": "ctsms-control-larger",
        "name": singleLineTextName,
        "id": singleLineTextId,
        "value": (value.textValue != null ? value.textValue : '')
    }).puiinputtext();

    return [ singleLineTextHidden, singleLineText ].concat(_createUnit(context,value,value.textValue));
}
function _initSingleLineText(context,value,content) {
    var singleLineTextId = value.inquiry.id + '_single_line_text';
    if (value.inquiry.disabled) {
        $('#' + singleLineTextId).puiinputtext('disable');
    } else if (value.hasJsVar) {
        $('#' + singleLineTextId).on('change', function(event) {
            FieldCalculation.singleLineTextOnChange(value);
        }).on('keyup', function(event) {
            FieldCalculation.singleLineTextOnChange(value);
        });
    }
    $('#' + singleLineTextId).puitooltip({
        my: 'left bottom',
        at: 'left top',
        content: _getTooltipText(context,value)
    });
    _initUnit(context,value);
}

function setSingleLineTextVal(inquiryId,text) {

    var elem = $('#' + inquiryId + '_single_line_text');
    elem.val(text);
}

function getSingleLineTextVal(inquiryId) {

    var elem = $('#' + inquiryId + '_single_line_text');
    return elem.val();
}

function _createMultiLineText(context,value) {
    var multiLineTextName = 'text_' + value.inquiry.id;
    var multiLineTextId = value.inquiry.id + '_multi_line_text';
    var multiLineTextHiddenId = value.inquiry.id + '_multi_line_text_hidden';
    var multiLineTextHidden = $('<input>', {
        "type": "hidden",
        "name": multiLineTextName,
        "id": multiLineTextHiddenId,
        "disabled": !value.inquiry.disabled,
        "value": (value.textValue != null ? value.textValue : '')
    });
    var multiLineText = $('<textarea class="ctsms-textarea" name="' + multiLineTextName + '" id="' + multiLineTextId + '"/>');
    multiLineText.append(document.createTextNode((value.textValue != null ? value.textValue : '')));

    return [ multiLineTextHidden, multiLineText ];
}
function _initMultiLineText(context,value,content) {
    var multiLineTextId = value.inquiry.id + '_multi_line_text';
    $('#' + multiLineTextId).puiinputtextarea({

    });
    if (value.inquiry.disabled) {
        $('#' + multiLineTextId).puiinputtextarea('disable');
    } else if (value.hasJsVar) {
        $('#' + multiLineTextId).on('change', function(event) {
            FieldCalculation.multiLineTextOnChange(value);
        }).on('keyup', function(event) {
            FieldCalculation.multiLineTextOnChange(value);
        });
    }
    $('#' + multiLineTextId).puitooltip({
        my: 'left bottom',
        at: 'left top',
        content: _getTooltipText(context,value)
    });
}

function setMultiLineTextVal(inquiryId,text) {

    var elem = $('#' + inquiryId + '_multi_line_text');
    elem.val(text);
}

function getMultiLineTextVal(inquiryId) {

    var elem = $('#' + inquiryId + '_multi_line_text');
    return elem.val();
}


function _createCheckbox(context,value) {
    var checkboxName = 'boolean_' + value.inquiry.id;
    var checkboxId = value.inquiry.id + '_checkbox';
    var checkboxHiddenId = value.inquiry.id + '_checkbox_hidden';
    var checkboxHidden = $('<input type="hidden" name="' + checkboxName + '" id="' + checkboxHiddenId + '" value="' + (value.booleanValue ? 'true' : 'false') + '"' + (!value.inquiry.disabled ? ' disabled' : '') + '/>');
    var checkboxDefaultHiddenId = value.inquiry.id + '_checkbox_default_hidden';
    var checkboxDefaultHidden = $('<input type="hidden" name="' + checkboxName + '" id="' + checkboxDefaultHiddenId + '" value="false"' + (value.inquiry.disabled ? ' disabled' : '') + '/>');

    var checkbox = $('<input type="checkbox" name="' + checkboxName + '" id="' + checkboxId + '" value="true"' + (value.booleanValue ? ' checked="checked"' : '') + '/>');

    return [ checkboxHidden, checkboxDefaultHidden, checkbox ];
}
function _initCheckbox(context,value,content) {
    var checkboxId = value.inquiry.id + '_checkbox';
    $('#' + checkboxId).puicheckbox();
    if (value.inquiry.disabled) {
        $('#' + checkboxId).puicheckbox('disable');
    } else if (value.hasJsVar) {
        $('#' + checkboxId).on('change', function(event) {
            FieldCalculation.checkBoxOnChange(value);
        });
    }

}

function setCheckboxVal(inquiryId,checked) {

    var elem = $('#' + inquiryId + '_checkbox');
    if (checked) {
        elem.puicheckbox('check');
    } else {
        elem.puicheckbox('uncheck');
    }

}

function getCheckboxVal(inquiryId) {

    var elem = $('#' + inquiryId + '_checkbox');
    return elem.puicheckbox('isChecked');
}

function _createSelectOneDropdown(context,value) {
    var selectOneDropdownName = 'selection_' + value.inquiry.id;
    var selectOneDropdownId = value.inquiry.id + '_select_one_dropdown';
    var selectionSetValuesIdMap = _getSelectionSetValuesIdMap(value.selectionValues);
    var selectOneDropdownHiddenId = value.inquiry.id + '_select_one_dropdown_hidden';
    var selectOneDropdownHidden = $('<input type="hidden" name="' + selectOneDropdownName + '" id="' + selectOneDropdownHiddenId + '" value=""' + (!value.inquiry.disabled ? ' disabled' : '') + '/>');
    var result = [ selectOneDropdownHidden ];
    var selectOneDropdown = $('<select name="' + selectOneDropdownName + '" id="' + selectOneDropdownId + '"/>');
    var option = $('<option value=""/>');
    option.append(document.createTextNode(context.noSelectionLabel));
    selectOneDropdown.append(option);
    if (value.inquiry.field.selectionSetValues != null) {
        for (var i = 0; i < value.inquiry.field.selectionSetValues.length; i++) {
            var selectionSetValue = value.inquiry.field.selectionSetValues[i];
            if (selectionSetValue.id in selectionSetValuesIdMap) {
                var optionHiddenId = value.inquiry.id + '_' + selectionSetValue.id + '_select_one_dropdown_hidden';
                var optionHidden = $('<input type="hidden" name="' + selectOneDropdownName + '" id="' + optionHiddenId + '" value="' + selectionSetValue.id + '"' + (!value.inquiry.disabled ? ' disabled' : '') + '/>');
                result.push(optionHidden);
            }
            option = $('<option value="' + selectionSetValue.id + '"' + (selectionSetValue.id in selectionSetValuesIdMap ? ' selected="selected"' : '') + '/>');
            option.append(document.createTextNode(selectionSetValue.name));
            selectOneDropdown.append(option);
        }
    }

    result.push(selectOneDropdown);
    return result;
}
function _initSelectOneDropdown(context,value,content) {
    var selectOneDropdownId = value.inquiry.id + '_select_one_dropdown';
    $('#' + selectOneDropdownId).puidropdown({
        styleClass: 'ctsms-control',

        change: (!value.inquiry.disabled && value.hasJsVar ? function(event) {
            FieldCalculation.selectOneDropdownOnChange(value);
        } : null)
    });
    if (value.inquiry.disabled) {
        $('#' + selectOneDropdownId).puidropdown('disable');
    }

    $('#' + selectOneDropdownId).parent().parent().find('.ui-inputtext').puitooltip({
        my: 'left bottom',
        at: 'left top',
        content: _getTooltipText(context,value)
    });
}

function setSelectOneDropdownVal(inquiryId,selectionValueIds) {

    var elem = $('#' + inquiryId + '_select_one_dropdown');
    // apply calculated value returns selection id array; [] / null => clear
    // option values are strings; calculated selection ids may be numbers
    if (selectionValueIds != null && selectionValueIds.length > 0) {
        elem.puidropdown('selectValue', '' + selectionValueIds[0]);
    } else {
        elem.puidropdown('selectValue','');
    }
}

function getSelectOneDropdownVal(inquiryId) {

    var elem = $('#' + inquiryId + '_select_one_dropdown');
    var val = elem.puidropdown('getSelectedValue');
    if (val != null && val.length > 0) {
        return [ val ];
    }
    return [];
}

function _getSelectionSetValuesIdMap(selectionValues) {
    var result = {};
    if (selectionValues != null) {
        for (var i = 0; i < selectionValues.length; i++) {
            var selectionValue = selectionValues[i];
            result[selectionValue.id] = selectionValue;
        }
    }
    return result;
}

function _createSelectOneRadio(context,value,vertical) {
    var selectOneRadioName = 'selection_' + value.inquiry.id;
    var selectionSetValuesIdMap = _getSelectionSetValuesIdMap(value.selectionValues);
    var selectOneRadioHiddenId = value.inquiry.id + '_select_one_radio_hidden';
    var selectOneRadioHidden = $('<input type="hidden" name="' + selectOneRadioName + '" id="' + selectOneRadioHiddenId + '" value=""/>');
    var result = [ selectOneRadioHidden ];
    var selectOneRadioGridId = value.inquiry.id + '_select_one_radio';
    var grid = $('<div id="' + selectOneRadioGridId + '" class="ui-grid"/>');
    var row = null;
    if (value.inquiry.field.selectionSetValues != null) {
        for (var i = 0; i < value.inquiry.field.selectionSetValues.length; i++) {
            var selectionSetValue = value.inquiry.field.selectionSetValues[i];
            var radioId = value.inquiry.id + '_' + selectionSetValue.id + '_select_one_radio';

            if (selectionSetValue.id in selectionSetValuesIdMap) {
                var radioHiddenId = value.inquiry.id + '_' + selectionSetValue.id + '_select_one_radio_hidden';
                var radioHidden = $('<input type="hidden" name="' + selectOneRadioName + '" id="' + radioHiddenId + '" value="' + selectionSetValue.id + '"' + (!value.inquiry.disabled ? ' disabled' : '') + '/>');
                result.push(radioHidden);
            }

            var radio = $('<input type="radio" name="' + selectOneRadioName + '" id="' + radioId + '" value="' + selectionSetValue.id + '"' + (selectionSetValue.id in selectionSetValuesIdMap ? ' checked="checked"' : '') + '/>');
            var label = $('<label for="' + radioId + '" class="ui-widget" />');
            label.append(document.createTextNode(selectionSetValue.name));
            if (vertical || row == null) {
                row = $('<div class="ui-grid-row" style="margin-bottom: 4px;"/>');
                grid.append(row);
            }
            $('<div class="ui-grid-col-1"/>').append(radio).appendTo(row);
            if (vertical) {

                $('<div class="ui-grid-col-11" style="display:table;text-align:left;padding-top: 2px;"/>').append(label).appendTo(row);
            } else {
                $('<div class="ui-grid-col-2" style="display:table;text-align:left;padding-top: 2px;"/>').append(label).appendTo(row);


            }
        }
    }

    result.push(grid);
    return result;
}
function _initSelectOneRadio(context,value,content) {
    if (value.inquiry.field.selectionSetValues != null) {
        for (var i = 0; i < value.inquiry.field.selectionSetValues.length; i++) {
            var selectionSetValue = value.inquiry.field.selectionSetValues[i];
            var radioId = value.inquiry.id + '_' + selectionSetValue.id + '_select_one_radio';
            $('#' + radioId).puiradiobutton();
            if (value.inquiry.disabled) {
                $('#' + radioId).puiradiobutton('disable');
            } else if (value.hasJsVar) {
                $('#' + radioId).on('change', function(event) {
                    FieldCalculation.selectOneRadioOnChange(value);
                });
            }
        }
    }
    var selectOneRadioGridId = value.inquiry.id + '_select_one_radio';
    $('#' + selectOneRadioGridId).puitooltip({
        my: 'left bottom',
        at: 'left top',
        content: _getTooltipText(context,value)
    });
    $('#' + selectOneRadioGridId).off().on('mouseenter', function(event) {
        $('#' + selectOneRadioGridId).puitooltip('show');
    }).on('mouseleave', function(event) {
        $('#' + selectOneRadioGridId).puitooltip('hide');
    });

}
function setSelectOneRadioVal(inquiryId,selectionValueIds) {
    // apply calculated value returns selection id array; [] / null => clear
    // option values are strings; calculated selection ids may be numbers
    var id = (selectionValueIds != null && selectionValueIds.length > 0)
        ? selectionValueIds[0] : null;
    var elems = $('[id^="' + inquiryId + '_"] input[type="radio"]');
    elems.each(function() {
        var input = $(this);
        var match = (id != null && id !== '' && input.val() == id);
        if (match) {
            input.puiradiobutton('check');
        } else if (input.puiradiobutton('isChecked')) {
            // must clear other inputs; otherwise several stay checked and getValue()
            // returns the first (wrong) id — breaks valueEquals / delta after manual change
            // (puiradiobutton has no uncheck API)
            input.prop('checked', false);
            input.closest('.ui-radiobutton').children('.ui-radiobutton-box')
                .removeClass('ui-state-active ui-state-focus ui-state-hover')
                .children('.ui-radiobutton-icon').removeClass('fa fa-fw fa-circle');
        }
    });
}

function getSelectOneRadioVal(inquiryId) {
    var elems = $('[id^="' + inquiryId + '_"] input[type="radio"]');
    var result = [];
    elems.each(function(index, elem) {
        if ($(this).puiradiobutton('isChecked')) {
            result.push($(this).val());
        }
    });
    return result;
}

function _createSelectMany(context,value,vertical) {
    var selectManyName = 'selection_' + value.inquiry.id;
    var selectionSetValuesIdMap = _getSelectionSetValuesIdMap(value.selectionValues);
    var selectManyHiddenId = value.inquiry.id + '_select_many_hidden';
    var selectManyHidden = $('<input type="hidden" name="' + selectManyName + '" id="' + selectManyHiddenId + '" value=""/>');
    var result = [ selectManyHidden ];
    var selectManyGridId = value.inquiry.id + '_select_many';
    var grid = $('<div id="' + selectManyGridId + '" class="ui-grid"/>');
    var row = null;
    if (value.inquiry.field.selectionSetValues != null) {
        for (var i = 0; i < value.inquiry.field.selectionSetValues.length; i++) {
            var selectionSetValue = value.inquiry.field.selectionSetValues[i];
            var checkboxId = value.inquiry.id + '_' + selectionSetValue.id + '_select_many';

            if (selectionSetValue.id in selectionSetValuesIdMap) {
                var checkboxHiddenId = value.inquiry.id + '_' + selectionSetValue.id + '_select_many_hidden';
                var checkboxHidden = $('<input type="hidden" name="' + selectManyName + '" id="' + checkboxHiddenId + '" value="' + selectionSetValue.id + '"' + (!value.inquiry.disabled ? ' disabled' : '') + '/>');
                result.push(checkboxHidden);
            }

            var checkbox = $('<input type="checkbox" name="' + selectManyName + '" id="' + checkboxId + '" value="' + selectionSetValue.id + '"' + (selectionSetValue.id in selectionSetValuesIdMap ? ' checked="checked"' : '') + '/>');
            var label = $('<label for="' + checkboxId + '" class="ui-widget" />');
            label.append(document.createTextNode(selectionSetValue.name));
            if (vertical || row == null) {
                row = $('<div class="ui-grid-row" style="margin-bottom: 4px;"/>');
                grid.append(row);
            }
            $('<div class="ui-grid-col-1" />').append(checkbox).appendTo(row);
            if (vertical) {
                $('<div class="ui-grid-col-11" style="display:table;text-align:left;padding-top: 2px;"/>').append(label).appendTo(row);
            } else {
                $('<div class="ui-grid-col-2" style="display:table;text-align:left;padding-top: 2px;"/>').append(label).appendTo(row);
            }
        }
    }

    result.push(grid);
    return result;
}
function _initSelectMany(context,value,content) {
    if (value.inquiry.field.selectionSetValues != null) {
        for (var i = 0; i < value.inquiry.field.selectionSetValues.length; i++) {
            var selectionSetValue = value.inquiry.field.selectionSetValues[i];
            var checkboxId = value.inquiry.id + '_' + selectionSetValue.id + '_select_many';
            $('#' + checkboxId).puicheckbox();
            if (value.inquiry.disabled) {
                $('#' + checkboxId).puicheckbox('disable');
            } else if (value.hasJsVar) {
                $('#' + checkboxId).on('change', function(event) {
                    FieldCalculation.selectManyOnChange(value);
                });
            }
        }
    }
    var selectManyGridId = value.inquiry.id + '_select_many';
    $('#' + selectManyGridId).puitooltip({
        my: 'left bottom',
        at: 'left top',
        content: _getTooltipText(context,value)
    });
    $('#' + selectManyGridId).off().on('mouseenter', function(event) {
        $('#' + selectManyGridId).puitooltip('show');
    }).on('mouseleave', function(event) {
        $('#' + selectManyGridId).puitooltip('hide');
    });

}

function setSelectManyVal(inquiryId,selectionValueIds) {

    var elems = $('[id^="' + inquiryId + '_"] input[type="checkbox"]');
    // apply calculated value may pass null; treat as clear
    if (selectionValueIds == null) {
        selectionValueIds = [];
    }
    var ids = {};
    if (selectionValueIds instanceof Array) {
        for (var i = 0; i < selectionValueIds.length; i++) {
            if (selectionValueIds[i] instanceof Array) {
                throw new Error('value element is an array');
            }
            // option values are strings; calculated selection ids may be numbers
            ids['' + selectionValueIds[i]] = 1;
        }
    }
    elems.each(function(index, elem) {
        if ($(this).val() in ids) {
            $(this).puicheckbox('check');
        } else {
            $(this).puicheckbox('uncheck');
        }
    });
}

function getSelectManyVal(inquiryId) {

    var elems = $('[id^="' + inquiryId + '_"] input[type="checkbox"]');
    var result = [];
    elems.each(function(index, elem) {
        if ($(this).puicheckbox('isChecked')) {
            result.push($(this).val());
        }
    });
    return result;
}

function _isSelectMatrix(fieldType) {
    return fieldType == 'SELECT_MATRIX_ONE' || fieldType == 'SELECT_MATRIX_MANY';
}

function _getSelectionMatrix(selectionSetValues) {
    // like ctsms SelectionMatrix: the selection set values with the same row form one option group.
    // Rows and columns appear in the order their labels first occur in the (sorted) selection set values,
    // and a row/column pair without a selection set value is an empty (null) cell.
    var rowKey = function(selectionSetValue) {
        return '_' + (selectionSetValue.rowL10nKey != null ? selectionSetValue.rowL10nKey : selectionSetValue.row);
    };
    var columnKey = function(selectionSetValue) {
        return '_' + (selectionSetValue.columnL10nKey != null ? selectionSetValue.columnL10nKey : selectionSetValue.column);
    };
    var rowIndexes = {};
    var columnIndexes = {};
    var matrix = { rowLabels: [], columnLabels: [], cells: [] };
    var i, selectionSetValue;
    if (selectionSetValues != null) {
        for (i = 0; i < selectionSetValues.length; i++) {
            selectionSetValue = selectionSetValues[i];
            if (!rowIndexes.hasOwnProperty(rowKey(selectionSetValue))) {
                rowIndexes[rowKey(selectionSetValue)] = matrix.rowLabels.length;
                matrix.rowLabels.push(selectionSetValue.row);
            }
            if (!columnIndexes.hasOwnProperty(columnKey(selectionSetValue))) {
                columnIndexes[columnKey(selectionSetValue)] = matrix.columnLabels.length;
                matrix.columnLabels.push(selectionSetValue.column);
            }
        }
        for (i = 0; i < matrix.rowLabels.length; i++) {
            var cells = [];
            for (var j = 0; j < matrix.columnLabels.length; j++) {
                cells.push(null);
            }
            matrix.cells.push(cells);
        }
        for (i = 0; i < selectionSetValues.length; i++) {
            selectionSetValue = selectionSetValues[i];
            var row = matrix.cells[rowIndexes[rowKey(selectionSetValue)]];
            var columnIndex = columnIndexes[columnKey(selectionSetValue)];
            if (row[columnIndex] == null) {
                row[columnIndex] = selectionSetValue;
            }
        }
    }
    return matrix;
}

function _createSelectMatrix(context,value) {
    var one = (value.inquiry.field.fieldType.type == 'SELECT_MATRIX_ONE');
    var transposed = !!value.inquiry.field.matrixTransposed;
    var selectMatrixName = 'selection_' + value.inquiry.id;
    var selectionSetValuesIdMap = _getSelectionSetValuesIdMap(value.selectionValues);
    var matrix = _getSelectionMatrix(value.inquiry.field.selectionSetValues);
    // posts the field also if nothing is selected:
    var selectMatrixHidden = $('<input type="hidden" name="' + selectMatrixName + '" id="' + value.inquiry.id + '_select_matrix_hidden" value=""/>');
    var result = [ selectMatrixHidden ];

    var createCell = function(rowIndex,selectionSetValue) {
        var cell = $('<td class="ctsms-select-matrix-cell"/>');
        if (selectionSetValue != null) {
            var inputId = value.inquiry.id + '_' + selectionSetValue.id + '_select_matrix';
            var checked = (selectionSetValue.id in selectionSetValuesIdMap);
            if (checked) {
                var inputHiddenId = value.inquiry.id + '_' + selectionSetValue.id + '_select_matrix_hidden';
                result.push($('<input type="hidden" name="' + selectMatrixName + '" id="' + inputHiddenId + '" value="' + selectionSetValue.id + '"' + (!value.inquiry.disabled ? ' disabled' : '') + '/>'));
            }
            // a radio group per row (option group): selection_<inquiry id>_<row index>
            var input = $('<input type="' + (one ? 'radio' : 'checkbox') + '" name="' + selectMatrixName + (one ? '_' + rowIndex : '') + '" id="' + inputId + '" value="' + selectionSetValue.id + '"' + (checked ? ' checked="checked"' : '') + '/>');
            // like ctsms, the value's name labels its radio/checkbox for screen readers (visually hidden) and is its tooltip
            var label = $('<label for="' + inputId + '" class="ctsms-select-matrix-item-label"/>').append(document.createTextNode(selectionSetValue.name != null ? selectionSetValue.name : ''));
            cell.attr('title',selectionSetValue.name).append(input).append(label);
        }
        return cell;
    };
    var createLabelCell = function(tag,text) {
        return $('<' + tag + ' class="ctsms-select-matrix-label"/>').append(document.createTextNode(text != null ? text : ''));
    };

    var headLabels = (transposed ? matrix.rowLabels : matrix.columnLabels);
    var verticalHead = (headLabels.length > context.selectMatrixVerticalHeadCount);
    var table = $('<table class="ctsms-select-matrix-table' + (transposed ? ' ctsms-select-matrix-transposed' : '') + (verticalHead ? ' ctsms-select-matrix-vertical-head' : '') + '"/>');
    var headRow = $('<tr/>').append(createLabelCell('th',null));
    for (var h = 0; h < headLabels.length; h++) {
        var headLabel = (headLabels[h] != null ? headLabels[h] : '');
        // a long (vertical) head label is clipped to its column: the full text is its tooltip
        headRow.append($('<th class="ctsms-select-matrix-cell"/>').append($('<span class="ctsms-select-matrix-head-label"/>').attr('title',headLabel).append(document.createTextNode(headLabel))));
    }
    table.append($('<thead/>').append(headRow));
    var body = $('<tbody/>').appendTo(table);
    var r, c, line;
    if (transposed) {
        // each option group is a column, the column labels are the lines
        for (c = 0; c < matrix.columnLabels.length; c++) {
            line = $('<tr class="ctsms-select-matrix-row"/>').append(createLabelCell('td',matrix.columnLabels[c])).appendTo(body);
            for (r = 0; r < matrix.rowLabels.length; r++) {
                line.append(createCell(r,matrix.cells[r][c]));
            }
        }
    } else {
        for (r = 0; r < matrix.rowLabels.length; r++) {
            line = $('<tr class="ctsms-select-matrix-row"/>').append(createLabelCell('td',matrix.rowLabels[r])).appendTo(body);
            for (c = 0; c < matrix.columnLabels.length; c++) {
                line.append(createCell(r,matrix.cells[r][c]));
            }
        }
    }
    // narrow screens scroll the matrix inside the field instead of squeezing its columns (and breaking the head labels' words):
    table.css('min-width',(8 + headLabels.length * (verticalHead ? 2.5 : 6)) + 'em');

    result.push($('<div id="' + value.inquiry.id + '_select_matrix" class="ctsms-select-matrix"/>').append(table));
    return result;
}

function _initSelectMatrix(context,value,content) {
    var one = (value.inquiry.field.fieldType.type == 'SELECT_MATRIX_ONE');
    var selectMatrixId = value.inquiry.id + '_select_matrix';
    _getSelectMatrixInputs(value.inquiry.id).each(function() {
        var input = $(this);
        if (one) {
            input.puiradiobutton();
        } else {
            input.puicheckbox();
        }
        if (value.inquiry.disabled) {
            if (one) {
                input.puiradiobutton('disable');
            } else {
                input.puicheckbox('disable');
            }
        } else if (value.hasJsVar) {
            input.on('change', function(event) {
                FieldCalculation.selectMatrixOnChange(value);
            });
        }
    });
    $('#' + selectMatrixId).puitooltip({
        my: 'left bottom',
        at: 'left top',
        content: _getTooltipText(context,value)
    });
    $('#' + selectMatrixId).off().on('mouseenter', function(event) {
        $('#' + selectMatrixId).puitooltip('show');
    }).on('mouseleave', function(event) {
        $('#' + selectMatrixId).puitooltip('hide');
    });
}

function _getSelectMatrixInputs(inquiryId) {
    return $('#' + inquiryId + '_select_matrix').find('input[type="radio"], input[type="checkbox"]');
}

function setSelectMatrixVal(inquiryId,selectionValueIds) {
    // like ctsms FieldCalculation.registerSelectMatrix: distribute the ids to the rows;
    // apply calculated value may pass null; treat as clear
    if (selectionValueIds == null) {
        selectionValueIds = [];
    } else if (!(selectionValueIds instanceof Array)) {
        selectionValueIds = [ selectionValueIds ];
    }
    var ids = {};
    for (var i = 0; i < selectionValueIds.length; i++) {
        if (selectionValueIds[i] instanceof Array) {
            throw new Error('value element is an array');
        }
        // option values are strings; calculated selection ids may be numbers
        ids['' + selectionValueIds[i]] = 1;
    }
    var checkedRows = {};
    _getSelectMatrixInputs(inquiryId).each(function() {
        var input = $(this);
        var match = (input.val() in ids);
        if (input.is(':radio')) {
            // one selection per row: the first id of a row wins
            var row = input.attr('name');
            if (match && !(row in checkedRows)) {
                checkedRows[row] = true;
                input.puiradiobutton('check');
            } else if (input.puiradiobutton('isChecked')) {
                // puiradiobutton has no uncheck API (see setSelectOneRadioVal)
                input.prop('checked', false);
                input.closest('.ui-radiobutton').children('.ui-radiobutton-box')
                    .removeClass('ui-state-active ui-state-focus ui-state-hover')
                    .children('.ui-radiobutton-icon').removeClass('fa fa-fw fa-circle');
            }
        } else {
            input.puicheckbox(match ? 'check' : 'uncheck');
        }
    });
}

function getSelectMatrixVal(inquiryId) {
    // the selection ids of all rows
    var result = [];
    _getSelectMatrixInputs(inquiryId).each(function() {
        if ($(this).prop('checked')) {
            result.push($(this).val());
        }
    });
    return result;
}

function _createAutocomplete(context,value) {
    var autocompleteName = 'text_' + value.inquiry.id;
    var autocompleteId = value.inquiry.id + '_autocomplete';
    var autocompleteHiddenId = value.inquiry.id + '_autocomplete_hidden';
    var autocompleteHidden = $('<input>', {
        "type": "hidden",
        "name": autocompleteName,
        "id": autocompleteHiddenId,
        "disabled": !value.inquiry.disabled,
        "value": (value.textValue != null ? value.textValue : '')
    });

    var autocomplete = $('<input>', {
        "type": "text",
        "class": "ctsms-control-larger",
        "name": autocompleteName,
        "id": autocompleteId,
        "value": (value.textValue != null ? value.textValue : '')
    });
    return [ autocompleteHidden, autocomplete ];
}
function _initAutocomplete(context,value,content) {
    var autocompleteId = value.inquiry.id + '_autocomplete';
    var options = $.extend( true, {}, getFieldValueAutoCompleteConfig(value.inquiry.field) );
    if (!value.inquiry.disabled && value.hasJsVar) {
        options.select = function(event, item) {
            FieldCalculation.autoCompleteOnChange(value);
        };
    }
    $('#' + autocompleteId).puiautocomplete(options);
    if (value.inquiry.disabled) {
        $('#' + autocompleteId).puiautocomplete('disable');
    } else if (value.hasJsVar && !value.inquiry.field.strict) {
        $('#' + autocompleteId).on('change', function(event) {
            FieldCalculation.autoCompleteOnChange(value);
        }).on('keyup', function(event) {
            FieldCalculation.autoCompleteOnChange(value);
        });
    }
    $('#' + autocompleteId).puitooltip({
        my: 'left bottom',
        at: 'left top',
        content: _getTooltipText(context,value)
    });
}

function setAutocompleteVal(inquiryId,text) {

    var elem = $('#' + inquiryId + '_autocomplete');
    elem.val(text);
}

function getAutocompleteVal(inquiryId) {

    var elem = $('#' + inquiryId + '_autocomplete');
    return elem.val();
}

function _createSketchpadButton(buttonId, styleClass, tooltipText) {
    var content = $('<td/>');
    var button = $('<div id="' + buttonId + '" class="' + styleClass + '"/>');
    content.append(button);
    button.puitooltip({
        my: 'left bottom',
        at: 'left top',
        content: tooltipText
    });
    content.off().on('mouseenter', '#' + buttonId, null, function(event) {
        $('#' + buttonId).puitooltip('show');
    }).on('mouseleave', '#' + buttonId, null, function(event) {
        $('#' + buttonId).puitooltip('hide');
    });
    return content;
}

function _createSketchpad(context,value) {
    var sketchpadInputName = 'ink_' + value.inquiry.id;
    var sketchpadInputId = value.inquiry.id + '_sketchpad_input';
    var sketchpadDivId = value.inquiry.id + '_sketchpad';
    var sketchpadInput = $('<input>', {
        "type": "hidden",
        "name": sketchpadInputName,
        "id": sketchpadInputId,
        "value": (value.inkValue != null ? value.inkValue : '')
    });
    var style = '';
    var sketchpadDiv = $('<div class="sketchpad" id="' + sketchpadDivId + '" style="width:' +
        (value.inquiry.field.width == null ? '' : value.inquiry.field.width) + 'px;height:' +
        (value.inquiry.field.height == null ? '' : value.inquiry.field.height) + 'px;' + style + '"/>');

    var content = $('<span class="ctsms-sketch-content"/>');
    if (!value.inquiry.disabled) {
        var buttonRow = $('<tr/>');
        buttonRow.append(_createSketchpadButton(sketchpadDivId + "_regionToggler", "sketch-region-toggler-off", context.sketchToggleRegionTooltip));
        buttonRow.append(_createSketchpadButton(sketchpadDivId + "_drawEraseMode", "sketch-draw-mode", context.sketchDrawModeTooltip));
        buttonRow.append(_createSketchpadButton(sketchpadDivId + "_undo", "sketch-undo-disabled", context.sketchUndoTooltip));
        buttonRow.append(_createSketchpadButton(sketchpadDivId + "_redo", "sketch-redo-disabled", context.sketchRedoTooltip));
        buttonRow.append(_createSketchpadButton(sketchpadDivId + "_clear", "sketch-clear-disabled", context.sketchClearTooltip));
        buttonRow.append($('<td/>').append(document.createTextNode(' ')));
        buttonRow.append($('<td/>').append('<input type="text" id="' + sketchpadDivId + '_colorPicker' + '"/>'));
        buttonRow.append(_createSketchpadButton(sketchpadDivId + "_penWidth0", "sketch-pen-width-0-disabled", context.sketchPenWidth0Tooltip));
        buttonRow.append(_createSketchpadButton(sketchpadDivId + "_penWidth1", "sketch-pen-width-1-disabled", context.sketchPenWidth1Tooltip));
        buttonRow.append(_createSketchpadButton(sketchpadDivId + "_penWidth2", "sketch-pen-width-2", context.sketchPenWidth2Tooltip));
        buttonRow.append(_createSketchpadButton(sketchpadDivId + "_penWidth3", "sketch-pen-width-3-disabled", context.sketchPenWidth3Tooltip));
        buttonRow.append(_createSketchpadButton(sketchpadDivId + "_penOpacity0", "sketch-pen-opacity-0", context.sketchPenOpacity0Tooltip));
        buttonRow.append(_createSketchpadButton(sketchpadDivId + "_penOpacity1", "sketch-pen-opacity-1-disabled", context.sketchPenOpacity1Tooltip));
        buttonRow.append(_createSketchpadButton(sketchpadDivId + "_penOpacity2", "sketch-pen-opacity-2-disabled", context.sketchPenOpacity2Tooltip));

        var table = $('<table class="sketch-toolbar-table"/>');
        table.append(buttonRow);

        content.append(table);
    }
    content.append(sketchpadDiv);

    return [ sketchpadInput, content ];
}
function _initSketchpad(context,value,content) {

    var sketchpadInputId = value.inquiry.id + '_sketchpad_input';
    var sketchpadDivId = value.inquiry.id + '_sketchpad';
    var args = [ value.inkValue == null ? '' : value.inkValue,
        sketchpadInputId,
        sketchpadDivId,
        value.inquiry.field.width == null ? 0 : value.inquiry.field.width,
        value.inquiry.field.height == null ? 0 : value.inquiry.field.height,
        context.ctsmsBaseUri + 'inputfieldimage?inputfieldid=' + value.inquiry.field.id,
        !value.inquiry.disabled,
        value.hasJsVar ? 'FieldCalculation.sketchOnChange("'+ value.inquiry.jsVariableName +'",' + value.index + ',this)' : null,
        null // strokesId -> region edit on if provided
    ];
    for (var i = 0; i < value.inquiry.field.selectionSetValues.length; i++) {
        var selectionSetValue = value.inquiry.field.selectionSetValues[i];
        args.push(selectionSetValue.inkRegions);
    }
    return Sketch.initSketch.apply(this,args);
}

// FILE: the hidden file_<inquiry id> input holds the value state
// ('' = clear, '<file id>' = keep the saved file, 'new' = upload in fileupload_<inquiry id>, 'pending' = keep the not yet saved upload).
// The layout follows the ctsms upload control (inputFieldRow.xhtml): a label line with the file link, then a pane with a button bar
// and a content area for the thumbnail and the camera live view.
var _fileCameras = {};
var _filePreviewUrls = {};

function _createFileInput(context,value) {
    var inquiryId = value.inquiry.id;
    var fileValue = value.fileValue;
    var state = '';
    if (fileValue != null) {
        state = (value._filePending ? 'pending' : (fileValue.id != null ? '' + fileValue.id : ''));
    }
    var stateInput = $('<input type="hidden" name="file_' + inquiryId + '" id="' + inquiryId + '_file_state"/>').val(state);
    var content = $('<div class="ctsms-input-file"/>');
    content.append($('<div id="' + inquiryId + '_file_label" class="ctsms-input-file-label"/>'));
    var panel;
    var current = $('<div id="' + inquiryId + '_file_current" class="ctsms-input-file-current" style="display:none;"/>');
    if (!value.inquiry.disabled) {
        var fileInput = $('<input type="file" name="fileupload_' + inquiryId + '" id="' + inquiryId + '_file_input" class="ui-helper-hidden-accessible"/>');
        var accept = _getFileAccept(context,value.inquiry.field);
        if (accept.length > 0) {
            fileInput.attr('accept',accept);
        }
        var upload = $('<div id="' + inquiryId + '_file_upload" class="ui-widget ctsms-upload-control"/>');
        var buttons = $('<div class="fileupload-buttonbar ui-widget-header ui-corner-top"/>');
        buttons.append(fileInput);
        buttons.append($('<button type="button" id="' + inquiryId + '_file_upload_button"/>').text(context.fileUploadLabel));
        if (value.inquiry.field.photo) {
            buttons.append($('<button type="button" id="' + inquiryId + '_file_camera_button"/>').text(context.fileCameraLabel));
            buttons.append($('<button type="button" id="' + inquiryId + '_file_capture_button"/>').text(context.fileTakePhotoLabel));
        }
        buttons.append($('<button type="button" id="' + inquiryId + '_file_clear_button"/>').text(context.fileClearLabel));
        upload.append(buttons);
        var uploadContent = $('<div class="fileupload-content ui-widget-content ui-corner-bottom"/>');
        uploadContent.append(current);
        if (value.inquiry.field.photo) {
            var camera = $('<div id="' + inquiryId + '_file_camera" class="ctsms-photocam" style="display:none;"/>');
            var viewport = $('<div class="ctsms-photocam-viewport"/>');
            viewport.append($('<video id="' + inquiryId + '_file_camera_video" class="ctsms-photocam-video" autoplay playsinline muted/>'));
            viewport.append($('<div id="' + inquiryId + '_file_camera_status" class="ctsms-photocam-status" style="display:none;"/>'));
            camera.append(viewport);
            uploadContent.append(camera);
            // like ctsms, the live view goes next to the current image, the camera selector on its own below
            uploadContent.append($('<select id="' + inquiryId + '_file_camera_devices" class="ctsms-photocam-devices" style="display:none;"/>'));
        }
        upload.append(uploadContent);
        panel = upload;
    } else {
        panel = current;
    }
    // the label line goes next to the field label, the panel below
    return { input: [ stateInput, content ], panel: panel };
}

function _initFileInput(context,value,content) {
    var inquiryId = value.inquiry.id;
    if (!value.inquiry.disabled) {
        var fileInput = $('#' + inquiryId + '_file_input');
        fileInput.on('change', function(event) {
            var file = (this.files != null && this.files.length > 0) ? this.files[0] : null;
            if (file != null) {
                _setFileInputFile(context,value,file);
            }
        });
        $('#' + inquiryId + '_file_upload_button').puibutton({
            icon: 'fa-folder-open',
            click: function(event) {
                fileInput.removeAttr('capture').trigger('click');
            }
        });
        $('#' + inquiryId + '_file_clear_button').puibutton({
            icon: 'fa-times',
            click: function(event) {
                fileInput.val('');
                // the cleared file must not be restored when a later file is rejected
                value.fileValue = null;
                value._filePending = false;
                $('#' + inquiryId + '_file_state').val('');
                _showFileInfo(context,value,null,false);
                _fileOnChange(value,null);
            }
        });
        if (value.inquiry.field.photo) {
            if (_fileCameras[inquiryId] != null) {
                // the field was rendered again (e.g. another grid page): release the camera of the replaced one
                _fileCameras[inquiryId].stop();
            }
            var camera = new _FileCamera(context,value);
            _fileCameras[inquiryId] = camera;
            $('#' + inquiryId + '_file_camera_button').puibutton({
                icon: 'fa-video-camera',
                click: function(event) {
                    camera.toggle();
                }
            });
            $('#' + inquiryId + '_file_capture_button').puibutton({
                icon: 'fa-camera',
                click: function(event) {
                    camera.capture();
                }
            });
            $('#' + inquiryId + '_file_capture_button').puibutton('disable');
        }
        // drop a file onto the pane, also while the camera is open:
        var upload = $('#' + inquiryId + '_file_upload');
        upload.on('dragenter dragover', function(event) {
            event.preventDefault();
            event.stopPropagation();
            upload.addClass('ctsms-upload-control-dragover');
        }).on('dragleave', function(event) {
            if (event.target === this || !$.contains(this, event.relatedTarget)) {
                upload.removeClass('ctsms-upload-control-dragover');
            }
        }).on('drop', function(event) {
            event.preventDefault();
            event.stopPropagation();
            upload.removeClass('ctsms-upload-control-dragover');
            var transfer = event.originalEvent.dataTransfer;
            if (transfer != null && transfer.files != null && transfer.files.length > 0) {
                var file = transfer.files[0];
                if (_setFileInputFiles(inquiryId, file)) {
                    _setFileInputFile(context,value,file);
                }
            }
        });
    }
    _showFileInfo(context,value,value.fileValue,value._filePending);
}

function _setFileInputFiles(inquiryId,file) {
    // puts the (dropped or captured) file into the upload input, so it is posted with the form
    try {
        var transfer = new DataTransfer();
        transfer.items.add(file);
        $('#' + inquiryId + '_file_input')[0].files = transfer.files;
        return true;
    } catch (e) {
        setMessages('warn',[ { messageId: inquiryId, summary: '' + e, detail: '' } ]);
    }
    return false;
}

function _setFileInputFile(context,value,file) {
    var inquiryId = value.inquiry.id;
    if (context.fileSizeLimit != null && file.size > context.fileSizeLimit) {
        $('#' + inquiryId + '_file_input').val('');
        setMessages('warn',[ { messageId: inquiryId, summary: context.fileSizeLimitExceededMessage, detail: '' } ]);
        if ($('#' + inquiryId + '_file_state').val() == 'new') {
            // the previously selected upload is gone with the cleared input, fall back to the server-known state
            var restoredFileValue = (value.fileValue != null && (value._filePending || value.fileValue.id != null)) ? value.fileValue : null;
            var state = '';
            if (restoredFileValue != null) {
                state = (value._filePending ? 'pending' : '' + restoredFileValue.id);
            }
            $('#' + inquiryId + '_file_state').val(state);
            _showFileInfo(context,value,restoredFileValue,value._filePending);
            _fileOnChange(value,restoredFileValue);
        }
        return;
    }
    // drop the message of a previously rejected file
    $('#' + inquiryId + '_message').puimessages('clear');
    $('#' + inquiryId + '_file_state').val('new');
    var mimeType = _getFileMimeType(context,file.type);
    var fileValue = {
        fileName: file.name,
        size: file.size,
        contentType: { mimeType: file.type, image: /^image\//i.test(file.type), nodeStyleClass: (mimeType != null ? mimeType.nodeStyleClass : null) }
    };
    _showFileInfo(context,value,fileValue,true,file);
    _fileOnChange(value,fileValue);
}

function _fileOnChange(value,fileValue) {
    if (value.hasJsVar) {
        FieldCalculation.fileOnChange(value.inquiry.jsVariableName, value.index, fileValue == null ? null : {
            fileName: fileValue.fileName,
            mimeType: fileValue.contentType != null ? fileValue.contentType.mimeType : null,
            image: fileValue.contentType != null ? fileValue.contentType.image : false,
            size: fileValue.size
        });
    }
}

function _showFileInfo(context,value,fileValue,pending,file) {
    // file: the File of a new upload or capture, not yet on the server
    var inquiryId = value.inquiry.id;
    var label = $('#' + inquiryId + '_file_label');
    label.empty();
    var hasFile = (fileValue != null && fileValue.fileName != null);
    if (hasFile) {
        var template = (context.fileLinkLabel != null && context.fileLinkLabel.indexOf('%s') >= 0) ? context.fileLinkLabel : '%s (%s)';
        var text = sprintf(template, fileValue.fileName, _formatFileSize(fileValue.size));
        var link;
        if (!pending && fileValue.id != null && value.id != null) {
            link = $('<a target="_blank"/>').attr('href', context.uriBase + '/inquiry/file/' + inquiryId);
        } else {
            link = $('<span/>');
        }
        var nodeStyleClass = (fileValue.contentType != null ? fileValue.contentType.nodeStyleClass : null);
        link.addClass('ctsms-input-file-link ctsms-field-icon ctsms-mimetype-unknown' + (nodeStyleClass != null && nodeStyleClass.length > 0 ? ' ' + nodeStyleClass : ''));
        label.append(link.text(text));
    } else {
        label.append($('<span class="ctsms-input-file-link ui-state-disabled"/>').text(context.noFileLinkLabel));
    }
    if (!value.inquiry.disabled) {
        $('#' + inquiryId + '_file_clear_button').puibutton(hasFile ? 'enable' : 'disable');
    }
    // thumbnail: re-encoded by the server for saved and pending files, a local preview of raster images for a new one,
    // never the uploaded content itself (could be html/svg):
    var current = $('#' + inquiryId + '_file_current');
    current.empty().hide();
    if (_filePreviewUrls[inquiryId] != null) {
        URL.revokeObjectURL(_filePreviewUrls[inquiryId]);
        delete _filePreviewUrls[inquiryId];
    }
    $('#' + inquiryId + '_file_upload').removeClass('ctsms-upload-control-file');
    var src = null;
    if (hasFile && fileValue.contentType != null && fileValue.contentType.image) {
        if (file != null) {
            if (/^image\/(jpeg|pjpeg|png|gif|bmp|webp)$/i.test(file.type) && typeof URL !== 'undefined' && URL.createObjectURL) {
                src = URL.createObjectURL(file);
                _filePreviewUrls[inquiryId] = src;
            }
        } else if (pending || (fileValue.id != null && value.id != null)) {
            src = context.uriBase + '/inquiry/file/' + inquiryId + '/thumbnail?ts=' + new Date().getTime();
        }
    }
    if (src != null) {
        var image = $('<img class="ctsms-input-file-image-preview"/>').attr('alt', fileValue.fileName);
        image.on('error', function() {
            current.empty().hide();
            $('#' + inquiryId + '_file_upload').removeClass('ctsms-upload-control-file');
        });
        current.append(image.attr('src', src)).show();
        $('#' + inquiryId + '_file_upload').addClass('ctsms-upload-control-file');
    }
}

function _formatFileSize(bytes) {
    // same format as CommonUtil.humanReadableByteCount
    if (bytes == null) {
        return '';
    }
    var unit = 1024;
    if (bytes < unit) {
        return bytes + ' B';
    }
    var exp = Math.min(Math.floor(Math.log(bytes) / Math.log(unit)), 6);
    return (bytes / Math.pow(unit, exp)).toFixed(1) + ' ' + 'KMGTPE'.charAt(exp - 1) + 'iB';
}

function _getFileMimeType(context,mimeType) {
    if (mimeType != null && context.fileMimeTypes != null) {
        for (var i = 0; i < context.fileMimeTypes.length; i++) {
            if (context.fileMimeTypes[i].mimeType == mimeType) {
                return context.fileMimeTypes[i];
            }
        }
    }
    return null;
}

function _getFileAccept(context,field) {
    // the allowed file types of a photo field are ignored: it accepts all INPUT_FIELD_VALUE_FILE types
    var mimeTypes = (!field.photo && field.allowedMimeTypes != null && field.allowedMimeTypes.length > 0) ? field.allowedMimeTypes : context.fileMimeTypes;
    var accept = [];
    if (mimeTypes != null) {
        for (var i = 0; i < mimeTypes.length; i++) {
            var extensions = (mimeTypes[i].fileNameExtensions != null ? mimeTypes[i].fileNameExtensions.split(/[\s,;|]+/) : []);
            var hasExtension = false;
            for (var j = 0; j < extensions.length; j++) {
                if (extensions[j].length > 0) {
                    accept.push('.' + extensions[j].replace(/^\./, ''));
                    hasExtension = true;
                }
            }
            if (!hasExtension && mimeTypes[i].mimeType != null && mimeTypes[i].mimeType.length > 0) {
                accept.push(mimeTypes[i].mimeType);
            }
        }
    }
    return accept.join(',');
}

// the camera of photo FILE fields, a port of the ctsms photoCam.js widget: opened with the camera button, the capture button
// is enabled only while the live view plays, and the live view stays open after a capture.
var _FILE_CAMERA_DEVICE_ID_STORAGE_KEY = 'ctsms.photoCam.deviceId';
var _FILE_CAMERA_STATUS_TIMEOUT = 3000;
var _FILE_CAMERA_START_RETRIES = 3;
var _FILE_CAMERA_START_RETRY_DELAY = 1000;
var _FILE_CAMERA_JPEG_QUALITY = 0.92;
var _FILE_CAMERA_WIDTH = 1920;
var _FILE_CAMERA_HEIGHT = 1080;

function _stopMediaStream(stream) {
    if (stream && stream.getTracks) {
        var tracks = stream.getTracks();
        for (var i = 0; i < tracks.length; i++) {
            tracks[i].stop();
        }
    }
}

function _loadFileCameraDeviceId() {
    try {
        return window.localStorage.getItem(_FILE_CAMERA_DEVICE_ID_STORAGE_KEY);
    } catch (e) {
        return null;
    }
}

function _storeFileCameraDeviceId(deviceId) {
    try {
        if (deviceId) {
            window.localStorage.setItem(_FILE_CAMERA_DEVICE_ID_STORAGE_KEY, deviceId);
        } else {
            window.localStorage.removeItem(_FILE_CAMERA_DEVICE_ID_STORAGE_KEY);
        }
    } catch (e) {
    }
}

function _FileCamera(context,value) {
    var inquiryId = value.inquiry.id;
    this.context = context;
    this.value = value;
    this.inquiryId = inquiryId;
    this.msgs = context.photoCamMessages || {};
    this.jq = $('#' + inquiryId + '_file_camera');
    this.video = $('#' + inquiryId + '_file_camera_video')[0];
    this.devices = $('#' + inquiryId + '_file_camera_devices');
    this.status = $('#' + inquiryId + '_file_camera_status');
    this.requestCount = 0;
    this.statusTimer = null;
    this.stream = null;
    this.pending = false;
    this.live = false;
    this.resume = false;

    var _self = this;
    $(this.video).on('loadedmetadata resize', function() {
        if (this.videoWidth && this.videoHeight) {
            this.parentNode.style.aspectRatio = this.videoWidth + ' / ' + this.videoHeight;
        }
    });
    $(this.video).on('playing', function() {
        if (_self.stream) {
            _self.setLive(true);
        }
    });
    this.devices.on('change', function() {
        var deviceId = $(this).val();
        _storeFileCameraDeviceId(deviceId);
        _self.start(deviceId);
    });
    var eventNamespace = '.filecamera_' + inquiryId;
    $(window).off('pagehide' + eventNamespace).on('pagehide' + eventNamespace, function() {
        _self.stop();
    });
    $(document).off('visibilitychange' + eventNamespace).on('visibilitychange' + eventNamespace, function() {
        if (document.hidden) {
            if (_self.stream || _self.pending) {
                _self.resume = true;
                _self.stop();
            }
        } else if (_self.resume) {
            _self.resume = false;
            if (_self.isOpen() && $.contains(document.documentElement, _self.video)) {
                _self.start(_loadFileCameraDeviceId());
            }
        }
    });

    this.supported = false;
    if (window.isSecureContext === false) {
        this.showStatus(this.msgs.insecureContext);
    } else if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia || typeof DataTransfer === 'undefined') {
        this.showStatus(this.msgs.notSupported);
    } else {
        this.supported = true;
    }
}

_FileCamera.prototype.isOpen = function() {
    return this.jq.css('display') !== 'none';
};

_FileCamera.prototype.setOpen = function(open) {
    if (open) {
        this.jq.show();
    } else {
        this.jq.hide();
    }
    $('#' + this.inquiryId + '_file_upload').toggleClass('ctsms-upload-control-camera', open);
};

_FileCamera.prototype.open = function() {
    this.setOpen(true);
    if (this.supported) {
        if (!this.stream && !this.pending) {
            this.start(_loadFileCameraDeviceId());
        }
    } else {
        // no webcam access (e.g. no https): let the device's file picker offer the camera too
        $('#' + this.inquiryId + '_file_input').attr('capture', 'environment').trigger('click');
    }
};

_FileCamera.prototype.close = function() {
    this.stop();
    this.setOpen(false);
};

_FileCamera.prototype.toggle = function() {
    if (this.isOpen()) {
        this.close();
    } else {
        this.open();
    }
};

_FileCamera.prototype.attach = function(stream, deviceId) {
    this.stream = stream;
    this.video.srcObject = stream;
    var playing = this.video.play();
    if (playing && playing.then) {
        playing.then(null, function() {
        });
    }
    var tracks = stream.getVideoTracks ? stream.getVideoTracks() : [];
    var streamDeviceId = (tracks.length > 0 && tracks[0].getSettings ? tracks[0].getSettings().deviceId : null);
    this.listDevices(streamDeviceId || deviceId);
};

_FileCamera.prototype.start = function(deviceId, retries) {
    this.stop();
    this.showStatus(null);
    if (retries === undefined) {
        retries = _FILE_CAMERA_START_RETRIES;
    }
    var constraints = {
        width: { ideal: _FILE_CAMERA_WIDTH },
        height: { ideal: _FILE_CAMERA_HEIGHT }
    };
    if (deviceId) {
        constraints.deviceId = { exact: deviceId };
    }
    var _self = this;
    var request = ++this.requestCount;
    this.pending = true;
    navigator.mediaDevices.getUserMedia({
        video: constraints,
        audio: false
    }).then(function(stream) {
        // a later start or stop (e.g. a repeated click while the permission prompt was open) supersedes this request
        if (request !== _self.requestCount) {
            _stopMediaStream(stream);
            return;
        }
        _self.pending = false;
        if (!_self.isOpen() || !$.contains(document.documentElement, _self.video)) {
            _stopMediaStream(stream);
            return;
        }
        _self.attach(stream, deviceId);
    }, function(error) {
        if (request !== _self.requestCount) {
            return;
        }
        _self.pending = false;
        var retrying = retries < _FILE_CAMERA_START_RETRIES;
        if (retries > 0 && error && (error.name === 'NotReadableError' || error.name === 'TrackStartError' || error.name === 'AbortError' || (retrying && error.name === 'NotFoundError'))) {
            _self.pending = true;
            window.setTimeout(function() {
                if (request === _self.requestCount) {
                    _self.start(deviceId, retries - 1);
                }
            }, _FILE_CAMERA_START_RETRY_DELAY);
        } else if (retrying && error && error.name === 'NotFoundError') {
            _self.showStatus(_self.msgs.notReadable);
        } else if (deviceId && error && (error.name === 'OverconstrainedError' || error.name === 'NotFoundError')) {
            _storeFileCameraDeviceId(null);
            _self.start(null);
        } else {
            _self.showError(error);
        }
    });
};

_FileCamera.prototype.setLive = function(live) {
    if (this.live !== live) {
        this.live = live;
        $('#' + this.inquiryId + '_file_capture_button').puibutton(live ? 'enable' : 'disable');
    }
};

_FileCamera.prototype.stop = function() {
    this.setLive(false);
    this.requestCount++;
    this.pending = false;
    if (this.stream) {
        _stopMediaStream(this.stream);
        this.stream = null;
    }
    if (this.video) {
        this.video.srcObject = null;
    }
};

_FileCamera.prototype.listDevices = function(currentDeviceId) {
    if (!navigator.mediaDevices.enumerateDevices) {
        return;
    }
    var _self = this;
    navigator.mediaDevices.enumerateDevices().then(function(devices) {
        var cameras = [];
        for (var i = 0; i < devices.length; i++) {
            if (devices[i].kind === 'videoinput') {
                cameras.push(devices[i]);
            }
        }
        _self.devices.empty();
        if (cameras.length < 2) {
            _self.devices.hide();
            return;
        }
        for (var j = 0; j < cameras.length; j++) {
            $('<option/>').val(cameras[j].deviceId).text(cameras[j].label || (_self.msgs.device + ' ' + (j + 1))).appendTo(_self.devices);
        }
        if (currentDeviceId) {
            _self.devices.val(currentDeviceId);
        }
        _self.devices.show();
    }, function() {
        _self.devices.hide();
    });
};

_FileCamera.prototype.showStatus = function(text, timeout) {
    if (this.statusTimer) {
        window.clearTimeout(this.statusTimer);
        this.statusTimer = null;
    }
    if (text) {
        this.status.text(text).show();
        if (timeout) {
            var _self = this;
            this.statusTimer = window.setTimeout(function() {
                _self.statusTimer = null;
                _self.status.hide();
            }, timeout);
        }
    } else {
        this.status.hide().text('');
    }
};

_FileCamera.prototype.showError = function(error) {
    var name = error && error.name ? error.name : String(error);
    switch (name) {
        case 'NotAllowedError':
        case 'PermissionDeniedError':
        case 'SecurityError':
            this.showStatus(this.msgs.permissionDenied);
            break;
        case 'NotFoundError':
        case 'DevicesNotFoundError':
        case 'OverconstrainedError':
            this.showStatus(this.msgs.noDevice);
            break;
        case 'NotReadableError':
        case 'TrackStartError':
            this.showStatus(this.msgs.notReadable);
            break;
        default:
            this.showStatus(sprintf(this.msgs.error || '%s', name));
    }
};

_FileCamera.prototype.capture = function() {
    if (!this.isOpen()) {
        this.open();
        return;
    }
    var video = this.video;
    if (!this.stream || !video || video.readyState < 2 || !video.videoWidth || !video.videoHeight) {
        if (this.stream || !this.status.is(':visible')) {
            this.showStatus(this.msgs.notReady, _FILE_CAMERA_STATUS_TIMEOUT);
        }
        return;
    }
    var canvas = document.createElement('canvas');
    canvas.width = video.videoWidth;
    canvas.height = video.videoHeight;
    canvas.getContext('2d').drawImage(video, 0, 0, canvas.width, canvas.height);
    var _self = this;
    canvas.toBlob(function(blob) {
        if (blob == null) {
            return;
        }
        try {
            // webcam_<yyyyMMddHHmmss>.jpg, like the ctsms webcam_file_name message
            var now = new Date();
            var timestamp = '' + now.getFullYear() + zeroFill(now.getMonth() + 1, 2) + zeroFill(now.getDate(), 2)
                + zeroFill(now.getHours(), 2) + zeroFill(now.getMinutes(), 2) + zeroFill(now.getSeconds(), 2);
            var file = new File([ blob ], 'webcam_' + timestamp + '.jpg', { type: 'image/jpeg' });
            if (_setFileInputFiles(_self.inquiryId, file)) {
                _setFileInputFile(_self.context,_self.value,file);
            }
        } catch (e) {
            setMessages('warn',[ { messageId: _self.inquiryId, summary: '' + e, detail: '' } ]);
        }
    }, 'image/jpeg', _FILE_CAMERA_JPEG_QUALITY);
};

function _stopFileCameras() {
    for (var inquiryId in _fileCameras) {
        if (_fileCameras.hasOwnProperty(inquiryId)) {
            _fileCameras[inquiryId].close();
        }
    }
}

function _createSpinner(context,value) {
    var spinnerName = 'long_' + value.inquiry.id;
    var spinnerId = value.inquiry.id + '_spinner';
    var spinnerHiddenId = value.inquiry.id + '_spinner_hidden';
    var spinnerHidden = $('<input type="hidden" name="' + spinnerName + '" id="' + spinnerHiddenId + '" value="' + (value.longValue != null ? value.longValue : '') + '"' + (!value.inquiry.disabled ? ' disabled' : '') + '/>');

    var spinnerClass = context.inputFieldIntegerText ? 'ctsms-control-integer' : 'ctsms-spinner';
    var spinner = $('<input type="text" class="' + spinnerClass + '" name="' + spinnerName + '" id="' + spinnerId + '" value="' + (value.longValue != null ? value.longValue : '') + '"/>');
    if (context.inputFieldIntegerText) {
        spinner.puiinputtext({

        });
    }

    return [ spinnerHidden, spinner ].concat(_createUnit(context,value,value.longValue));
}
function _initSpinner(context,value,content) {
    var spinnerId = value.inquiry.id + '_spinner';
    var $spinner = $('#' + spinnerId);
    if (context.inputFieldIntegerText) {
        $spinner.puiinputtext({

        });
        if (value.inquiry.disabled) {
            $spinner.puiinputtext('disable');
        }
    } else {
        $spinner.puispinner({

        });
        if (value.inquiry.disabled) {
            $spinner.puispinner('disable');
        }
    }
    if (!value.inquiry.disabled && value.hasJsVar) {
        $spinner.on('change', function(event) {
            FieldCalculation.integerOnChange(value);
        }).on('keyup', function(event) {
            FieldCalculation.integerOnChange(value);
        });
    }
    $spinner.puitooltip({
        my: 'left bottom',
        at: 'left top',
        content: _getTooltipText(context,value)
    });
    _initUnit(context,value);
}

function setSpinnerVal(inquiryId,val) {

    var elem = $('#' + inquiryId + '_spinner');
    elem.val(val);
}

function getSpinnerVal(inquiryId) {

    var elem = $('#' + inquiryId + '_spinner');
    return elem.val();
}

function _createDecimal(context,value) {
    var decimalName = 'float_' + value.inquiry.id;
    var decimalId = value.inquiry.id + '_decimal';
    var decimalHiddenId = value.inquiry.id + '_decimal_hidden';
    var decimalHidden = $('<input type="hidden" name="' + decimalName + '" id="' + decimalHiddenId + '" value="' + (value.floatValue != null ? value.floatValue : '') + '"' + (!value.inquiry.disabled ? ' disabled' : '') + '/>');

    var decimal = $('<input type="text" class="ctsms-control-float" name="' + decimalName + '" id="' + decimalId + '" value="' + _padDecimal(value.floatValue,value.inquiry.field.floatPrecision) + '"/>').puiinputtext({

    });

    return [ decimalHidden, decimal ].concat(_createUnit(context,value,value.floatValue));
}
function _initDecimal(context,value,content) {
    var decimalId = value.inquiry.id + '_decimal';
    if (value.inquiry.disabled) {
        $('#' + decimalId).puiinputtext('disable');
    } else if (value.hasJsVar) {
        $('#' + decimalId).on('change', function(event) {
            FieldCalculation.floatOnChange(value);
        }).on('keyup', function(event) {
            FieldCalculation.floatOnChange(value);
        });
    }
    $('#' + decimalId).puitooltip({
        my: 'left bottom',
        at: 'left top',
        content: _getTooltipText(context,value)
    });
    _initUnit(context,value);
}

function setDecimalVal(inquiryId,val) {
    var elem = $('#' + inquiryId + '_decimal');
    elem.val(val);
}
function getDecimalVal(inquiryId) {

    var elem = $('#' + inquiryId + '_decimal');
    return elem.val().replace(/,/,'.');

}

// a value with more decimals than the precision of the field is shown as it is
function _padDecimal(val,precision) {
    if (val == null) {
        return '';
    }
    if (precision != null && ('' + val).match(/^-?\d+(\.\d+)?$/)) {
        var padded = parseFloat(val).toFixed(precision);
        if (parseFloat(padded) == parseFloat(val)) {
            return padded;
        }
    }
    return val;
}

// the unit next to the input: a text if the field has one unit, a dropdown if it has several.
// field.units is undefined if ctsms does not support units.
function _hasUnitDropdown(value) {
    var units = value.inquiry.field.units;
    return units != null && units.length > 1;
}

function _createUnit(context,value,enteredValue) {
    var units = value.inquiry.field.units;
    if (units == null || units.length == 0) {
        return [];
    }
    if (!_hasUnitDropdown(value)) {
        return [ $('<span class="ctsms-inputfield-unit"/>').append(document.createTextNode(units[0].name)) ];
    }
    var i;
    var unitId = value.unit != null ? value.unit.id : null;
    if (unitId == null && (enteredValue == null || ('' + enteredValue).length == 0)) {
        for (i = 0; i < units.length; i++) {
            if (units[i].preset) {
                unitId = units[i].id;
            }
        }
    }
    var unitName = 'unit_' + value.inquiry.id;
    var unitHidden = $('<input type="hidden" name="' + unitName + '" id="' + value.inquiry.id + '_unit_hidden" value="' + (unitId != null ? unitId : '') + '"' + (!value.inquiry.disabled ? ' disabled' : '') + '/>');
    var unitDropdown = $('<select name="' + unitName + '" id="' + value.inquiry.id + '_unit"/>');
    unitDropdown.append($('<option value=""/>').append(document.createTextNode(context.noSelectionLabel)));
    for (i = 0; i < units.length; i++) {
        unitDropdown.append($('<option value="' + units[i].id + '"' + (units[i].id == unitId ? ' selected="selected"' : '') + '/>').append(document.createTextNode(units[i].name)));
    }
    return [ unitHidden, unitDropdown ];
}

function _initUnit(context,value) {
    if (!_hasUnitDropdown(value)) {
        return;
    }
    var unitDropdown = $('#' + value.inquiry.id + '_unit');
    unitDropdown.puidropdown({
        styleClass: 'ctsms-control-unit',
        change: (!value.inquiry.disabled && value.hasJsVar ? function(event) {
            FieldCalculation.unitOnChange(value);
        } : null)
    });
    if (value.inquiry.disabled) {
        unitDropdown.puidropdown('disable');
    }
}

function setUnitVal(inquiryId,unitId) {
    var elem = $('#' + inquiryId + '_unit');
    if (elem.length > 0) {
        elem.puidropdown('selectValue', unitId != null ? '' + unitId : '');
    }
}

function getUnitVal(inquiryId) {
    var elem = $('#' + inquiryId + '_unit');
    return elem.length > 0 ? elem.puidropdown('getSelectedValue') : null;
}

function _updateInquiryPbar(context) {

    var value = 0;
    if (context.trial != null && context.trial._activeInquiryCount > 0) {
        value = Math.round((context.trial._savedInquiryCount / context.trial._activeInquiryCount) * 100.0);
    }
    $('#inquiry_pbar').puiprogressbar({
        labelTemplate: sprintf(context.inquiriesPbarTemplate, +context.trial._savedInquiryCount, +context.trial._activeInquiryCount),
        value: value

    })

}

function _saveEnteredData(context,ajaxContext,callback,ui,updateUi) {
    if (!context.init) {
        context.checkForm = false;
        var uploadProgress = _createFileUploadProgress();
        if (_sanitizeForm(context)) {
            $.ajax({
                type: "POST",
                url: context.uriBase + '/inquiry/savepage',
                // multipart, so FILE uploads are posted with the page
                data: new FormData($('#form')[0]),
                processData: false,
                contentType: false,
                xhr: function() {
                    var xhr = $.ajaxSettings.xhr();
                    if (uploadProgress != null && xhr.upload) {
                        xhr.upload.addEventListener('progress', function(event) {
                            if (event.lengthComputable && event.total > 0) {
                                var value = Math.floor(event.loaded * 100 / event.total);
                                if (value != uploadProgress.puiprogressbar('option', 'value')) {
                                    uploadProgress.puiprogressbar('option', 'value', value);
                                }
                            }
                        });
                    }
                    return xhr;
                },
                complete: function() {
                    if (uploadProgress != null) {
                        uploadProgress.remove();
                    }
                },

                context: ajaxContext,
                error: function(jqXHR, textStatus, errorThrown) {
                    $.ajaxSettings.error(jqXHR, textStatus, errorThrown);
                    if (updateUi != null) {
                        updateUi(true);
                    }
                },
                success: function(data) {
                    context.trial = data;
                    setMessages('warn',null);
                    _loadPage(context,ajaxContext,callback,ui,updateUi);
                }
            });
        } else if (uploadProgress != null) {
            uploadProgress.remove();
        }
    } else {
        _loadPage(context,ajaxContext,callback,ui,updateUi);

    }
}

function _createFileUploadProgress() {
    // like the primefaces file upload: a progress bar in the wait dialog while the page is posted with files
    var uploading = false;
    $('#form input[type="file"]').each(function() {
        if (this.files != null && this.files.length > 0) {
            uploading = true;
        }
    });
    if (!uploading) {
        return null;
    }
    return $('<div class="ctsms-file-upload-progress"/>').appendTo($('#wait_dlg')).puiprogressbar({ effectSpeed: 0 });
}

function _loadPage(context,ajaxContext,callback,ui,updateUi) {
                $.ajax({

                    url: context.uriBase + '/inquiries',
                    data: { rows: ui.rows, first: ui.first, load_all_js_values: (context.init ? 1 : 0), visit: (context.visit != null ? context.visit : '') },

                    context: ajaxContext,
                    success: function(data, textStatus, jqXHR) {
                        context.trial = data.trial;
                        context.inquiryStatusVar = {
                            i: 0,
                            first: true,
                            last:null,
                            rows: data.rows.length,

                            category: null,
                            categoryFields: [],
                            fieldsToInit: [],
                            posted: 0,
                            toPost: 0
                        };
                        if(this.options.paginator) {
                            this.options.paginator.totalRecords = data.paginator.total_count;
                        };


                        callback.call(this, data.rows);
                        if (context.apiError != null) {
                            setMessages('warn', context.apiError );
                        }
                        // Apply JWT before FieldCalculation (complete runs after success).
                        // Pass restApiJwt in args like CTSMS PrimeFaces field-init callbacks.
                        applyRestApiJwtFromResponse(jqXHR);
                        var fieldCalculationArgs = {};
                        fieldCalculationArgs[AJAX_OPERATION_SUCCESS] = true;
                        fieldCalculationArgs[AJAX_INPUT_FIELD_VARIABLE_VALUES_BASE64] = data.js_rows_base64;

                        fieldCalculationArgs[AJAX_INPUT_FIELD_PROBAND_BASE64] = context.probandBase64;
                        fieldCalculationArgs[AJAX_INPUT_FIELD_TRIAL_BASE64] = context.trialBase64;
                        fieldCalculationArgs[AJAX_INPUT_FIELD_PROBAND_ADDRESSES_BASE64] = context.probandAddressesBase64;
                        fieldCalculationArgs[AJAX_INPUT_FIELD_LOCALE] = context.lang;
                        if (typeof REST_API_JWT !== 'undefined' && REST_API_JWT != null && REST_API_JWT.length > 0) {
                            fieldCalculationArgs[AJAX_REST_API_JWT] = REST_API_JWT;
                        }

                        if (context.init) {
                            FieldCalculation.handleInitInputFieldVariables(null,null,fieldCalculationArgs);
                            context.init = false;
                        } else {
                            FieldCalculation.handleUpdateInputFieldVariables(null,null,fieldCalculationArgs);
                        }
                        if (updateUi != null) {
                           updateUi(false);
                        }
                        _updateInquiryPbar(context);
                        hideWaitDlg();
                    }
                });
            }

function _getInquiryId(element) {
    return element.id.match(idRegexp)[2];
}

function _getTooltipText(context, value) {
    var result = value.inquiry.field.fieldType.name + ' ';
    if (value.inquiry.field.fieldType.type == 'TIMESTAMP') {
        if (value.inquiry.field.userTimeZone) {
            result += context.inputTimeLabel;
        } else {
            result += context.systemTimeLabel;
        }
    }
    if (value.inquiry.optional) {
        result += context.optionalLabel;
    } else {
        result += context.requiredLabel;
    }
    result += '.';
    var validationErrorMsg = value.inquiry.field.validationErrorMsg;
    if (validationErrorMsg != null && validationErrorMsg.length > 0) {
        result += ' ' + validationErrorMsg;
    }
    if (value.inquiry.field.floatPrecision != null && context.floatPrecisionLabel) {
        result += ' ' + sprintf(context.floatPrecisionLabel,value.inquiry.field.floatPrecision);
    }
    var units = value.inquiry.field.units;
    for (var i = 0; units != null && i < units.length; i++) {
        if (units[i].validationErrorMsg != null && units[i].validationErrorMsg.length > 0) {
            result += ' ' + units[i].name + ': ' + units[i].validationErrorMsg;
        }
    }
    return result;
}

function _sanitizeForm(context) {

    _stopFileCameras();

    if (context.checkForm) {
        if (context.trial._savedInquiryCount < context.trial._activeInquiryCount
            && (context.trial._postedInquiryCount + (context.saveAllPages ? 0 : context.trial._savedInquiryCount) + context.inquiryStatusVar.toPost) < context.trial._activeInquiryCount) {
            $('#incomplete_dlg').puidialog('show');
            return false;
        }
    }

    showWaitDlg();

    return true; // return false to cancel form action
}

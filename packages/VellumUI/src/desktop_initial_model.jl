"""Initial desktop values serialized once when a desktop or panel is exported.

An empty date is resolved from the viewer's local calendar when it is opened.
The nested Gallery and Scene have independent values, as do the editable and
default code palettes.
"""
function desktop_initial_model(name, settings)
    date = something(settings.date, "")
    gallery(text) = (;text, check=false, selected=0, angle=42, low=90, high=250,
        count=0, toggle=false, visible=true, interactive=true, opacity=100,
        combo=false, expanded=false, color=0, colorOpen=false, date,
        dateDraft=date, dateOpen=false, dateSelect="")
    canvasDemos = (;strokes=[], touches=(;), containerX=0.5, containerY=0.5,
        bezier=[(;x,y) for (x,y) in ((0.1,0.8),(0.3,0.1),(0.7,0.9),(0.9,0.2))],
        bezierIndex=0, order=["First","Second","Third","Fourth"], dragIndex=-1,
        bandAmplitude=50, miscCount=0, miscCheck=false, screenshotStatus="")
    demos = (;frameMargin=8, frameRound=6, frameStroke=2, frameShadow=8,
        popup=false, popupValue="First", tooltip=false,
        panel_top=true, panel_left=true, panel_right=false, stripWidth=35,
        layoutText="Edit this sample", layoutSize=18,
        code="# A simple Julia example\nfunction main()\n    println(\"Hello world!\")\nend\n",
        codeThemeOpen=false, codeDark=false, codeToken=0,
        codeLight=copy(settings.codeTheme.light), codeDarkColors=copy(settings.codeTheme.dark),
        codeLightDefault=copy(settings.codeTheme.light), codeDarkDefault=copy(settings.codeTheme.dark),
        codeLightHue=fill(-1,6), codeDarkHue=fill(-1,6), codeSelectionStart=0,
        codeSelectionEnd=0, codeCaret=0, codeFocused=false, codeScrollX=0, codeScrollY=0, completion="")
    diagnostic=(;events=[],clipText="Example text you can copy and paste",
        clipStatus="Use the keyboard shortcuts or Copy.",gridColumns=3,spacing=8,
        manualX=20,manualY=20,svgZoom=1,svgPixels=nothing,svgLoading=false,svgError=false,tess=4)
    return (;renderer="", gallery=gallery(name), scene=gallery(""), canvasDemos, demos, diagnostic,
        demo=false, panelOnly=false, hostTextSize=16, rendererMessage="", welcome=false,
        dockLeftPixels=282.0,dockRightPixels=160.0,welcomeScroll=0, welcomeMax=0, notes="", theme="system", backend=true,
        app="demos", appMenu=false, httpUrl="", httpStatus="Enter a URL and send a GET request.",
        httpResult="", httpPending=false, httpImageId=0, httpImageWidth=0, httpImageHeight=0,
        clockKernel=nothing, clockLoading=false, clockError="", clockCacheKey="",
        clockBatches=[], clockLineCount=0, renderCount=30, renderPalette=false, picker=false,
        pickerScroll=184, pickerMax=0, compactPickerScroll=0, compactPickerMax=0,
        file=false, continuous=false, zoom=0.70, panX=0, panY=0, scrollZoom=false,
        style=true, options=false, font=false, settingsScene=false, settingsRenderer=false,
        sync=settings.sync.initial, fontScale=settings.scale.initial, scaleDefault=settings.scale.initial,
        scaleMin=settings.scale.min, scaleMax=settings.scale.max, scaleStep=settings.scale.step,
        alignOptions=settings.alignment.options, textAlign=settings.alignment.initial,
        alignDefault=settings.alignment.initial, syncCaption=settings.sync.caption,
        settingsMaxPasses=2, settingsRepaintOnChange=false, settingsZoomFactor=1.0,
        settingsKeyboardZoom=true, settingsWarnDuplicateIds=false, settingsReduceTextureMemory=false,
        settingsProportionalOffsetPoints=0.0, settingsMonospaceOffsetPoints=0.0,
        settingsProportionalScale=1.0, settingsMonospaceScale=1.0, settingsProportionalOffset=0.0, settingsMonospaceOffset=0.0,
        settingsScroll=0, settingsMax=0, frameMs=0, frames=0, studio=false, scroll=(;), menu="")
end

"""Build independently retained browser demo windows."""
function browser_demo_windows(skip=String[])
    out = Any[]
    function add(key,title,panel;rect=(500,100,420,360))
        try
            if !(key in skip)
                spec = floating_window(key,title,rect;open=false,body=panel)
                append!(out,browser_desktop_windows((spec,)))
            end
        finally
            close(panel)
        end
    end
    add("textedit","TextEdit",mount(
        Label(:heading,"Edit the text and inspect its live value"),
        TextField(:text;text="Edit this text"),
        Label(:mirror,(:text,),text->string("You typed: ",text)),
        TextField(:second;text="Another independent field");size=(420,300)))
    add("undo-redo","Undo Redo",mount(
        Label(:instructions,"Use Ctrl-Z and Ctrl-Shift-Z to undo and redo."),
        TextField(:text;text="Edit this text"),
        Label(:mirror,(:text,),text->string("Current: ",text));size=(420,250)))
    add("scrolling","Scrolling",mount(
        Table(:rows,10_000;row_counts=(10_000,100_000));size=(500,400));rect=(460,100,520,440))
    add("highlighting","Highlighting",mount(
        Label(:heading,"Syntax colors"),CodeTheme(:theme),
        CodeLine(:line1,:theme,"# Edit the theme colors above"),
        CodeLine(:line2,:theme,"function hello(name)"),
        CodeLine(:line3,:theme,"    println(\"Hello, \" * name)"),
        CodeLine(:line4,:theme,"end");size=(480,350));rect=(480,100,500,390))
    add("font-book","Font Book",mount(
        Label(:heading,"Font samples"),
        Label(:latin,"Latin: The quick brown fox 0123456789"),
        Label(:symbols,"Symbols: 💻 🌙 ☀️ 🔧 🗄️"),
        TextField(:sample;text="Type your own sample");size=(480,300));rect=(480,100,500,340))
    for (key,title) in (("frame","Frame"),("modals","Modals"),("popups","Popups"),
                        ("tooltips","Tooltips"),("window-options","Window Options"),
                        ("panels","Panels"),("strip","Strip"),("text-layout","Text Layout"),
                        ("code-editor","Code Editor"),("completion","Completion"))
        key in skip && continue
        rect = key == "modals" ? (500,100,340,175) : (500,100,440,400)
        append!(out,browser_desktop_windows((floating_window(key,title,rect;open=false),)))
    end
    return out
end

"""Draw one serialized retained panel in a window's clipped content region."""
const desktop_body = Vellum.@browser (p,win)->begin
    @var body = win.body
    @var specs = body.widgets
    @var workspace = body.workspace
    @var x = win.x+8
    @var y = win.y+win.titleHeight+8
    @var width = Math.max(0,win.w-16)
    @var height = Math.max(0,win.h-win.titleHeight-16)
    @var numeric = (s,i)->s.numbers ? s.numbers[i] : s.first+i*s.step
    @var page = workspace ? workspace.active : -1
    @var n = workspace ? workspace.pages[page].captions.length : specs.length
    @var tabsHeight = workspace ? Math.min(30,height*0.20) : 0
    @var pitch = n ? (n===1 && !workspace && specs[0].kind==="table" ? height : Math.min(54,Math.max(0,(height-tabsHeight)/n))) : 0
    @var control = (s,i,kind,value,label,xx,yy,ww,hh,choice)->begin
        @var key = choice>=0 ? s.key+"-"+String(choice) : s.key
        @var h = p.hit(key,kind,value,label,xx,yy,ww,hh)
        h.bodyIndex = i
        h.bodyChoice = choice
        h.disabled = s.kind==="button" && !s.enabled
        return h
    end
    @var dateOverlay = nothing
    specs.forEach((s,i)->begin
        if (s.kind==="choice" || s.kind==="codetheme") && s.visible>=0 && !specs[s.visible].checked
            return
        end
        @var xx = x
        @var yy = y
        @var ww = width
        @var hh = 0
        @var label = s.key
        if workspace && s.kind==="tab"
            ww = width/workspace.pages.length
            xx = x+i*ww
            hh = tabsHeight
        elseif workspace && workspace.owner[i]!==page
            return
        else
            @var slot = workspace ? workspace.slot[i] : i
            yy = y+tabsHeight+slot*pitch
            hh = Math.max(0,pitch-Math.min(5,pitch/8))
            if workspace
                label = workspace.pages[page].captions[slot] || s.key
            end
        end
        if s.rect
            xx = x+s.rect[0]*width
            yy = y+s.rect[1]*height
            ww = s.rect[2]*width
            hh = s.rect[3]*height
        end
        if ww<=0 || hh<=0
            return
        end
        if s.kind==="date"
            p.rect(xx,yy,ww,hh,p.c.control)
            p.text(s.text+" v",xx+5,yy+hh*0.65,Math.min(14,hh*0.45),p.c.text,ww-10)
            @var openHit = control(s,i,"button","","Choose date "+s.text,xx,yy,ww,hh,-1)
            openHit.datePart = "open"
            openHit.expanded = s.open
            if s.open
                dateOverlay = ()->begin
                    @var pw = Math.min(210,width)
                    @var px = Math.max(x,Math.min(xx,x+width-pw))
                    @var below = Math.max(0,y+height-(yy+hh))
                    @var above = Math.max(0,yy-y)
                    @var scale = Math.min(1,Math.max(below,above)/178)
                    @var py = below>=above ? yy+hh : yy-178*scale
                    if scale<=0
                        return
                    end
                    @var cell = pw/7
                    @var parts = s.draft.split("-")
                    @var year = Number(parts[0])
                    @var month = Number(parts[1])
                    @var day = Number(parts[2])
                    p.rect(px,py,pw,178*scale,p.c.panel)
                    p.text("<",px+4,py+17*scale,12*scale,p.c.text,25)
                    p.text(String(month),px+pw/2-38,py+17*scale,12*scale,p.c.text,28)
                    p.text(String(year),px+pw/2-5,py+17*scale,12*scale,p.c.text,45)
                    p.text(">",px+pw-20,py+17*scale,12*scale,p.c.text,20)
                    @var prev = control(s,i,"button","","Previous month",px,py,pw/2,25*scale,-2)
                    prev.datePart = "prev"
                    @var next = control(s,i,"button","","Next month",px+pw/2,py,pw/2,25*scale,-3)
                    next.datePart = "next"
                    @var monthSelect = control(s,i,"button","","Select month",px+pw/2-40,py,32,25*scale,-6)
                    monthSelect.datePart = "select-month"
                    monthSelect.expanded = s.select==="month"
                    @var yearSelect = control(s,i,"button","","Select year",px+pw/2-7,py,52,25*scale,-7)
                    yearSelect.datePart = "select-year"
                    yearSelect.expanded = s.select==="year"
                    if !s.select
                    @var offset = ((@new Date(Date.UTC(year,month-1,1))).getUTCDay()+6)%7
                    @var days = (@new Date(Date.UTC(year,month,0))).getUTCDate()
                    @var n = 1
                    while n<=days
                        @var idx = offset+n-1
                        @var dx = px+(idx%7)*cell
                        @var dy = py+(25+Math.floor(idx/7)*21)*scale
                        if n===day
                            p.rect(dx,dy,cell,21*scale,p.c.selection)
                        end
                        p.text(String(n),dx+4,dy+15*scale,12*scale,p.c.text,cell-4)
                        @var dayHit = control(s,i,"button",n,"Day "+String(n),dx,dy,cell,21*scale,n)
                        dayHit.datePart = "day"
                        dayHit.pressed = n===day
                        n = n+1
                    end
                    end
                    if s.select
                        @var names = ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"]
                        @var j = 0
                        while j<12
                            @var val = s.select==="month" ? j+1 : Math.max(1000,Math.min(9988,year-5))+j
                            @var label = s.select==="month" ? names[j] : String(val)
                            @var cx = px+(j%3)*pw/3
                            @var cy = py+(27+Math.floor(j/3)*30)*scale
                            p.text(label,cx+4,cy+17*scale,12*scale,p.c.text,pw/3-4)
                            @var choice = control(s,i,"button",val,label,cx,cy,pw/3,30*scale,s.select==="month" ? 100+val : 10000+val)
                            choice.datePart = s.select
                            j = j+1
                        end
                    end
                    p.text("Cancel",px+4,py+169*scale,12*scale,p.c.text,pw/2-4)
                    p.text("Save",px+pw/2+4,py+169*scale,12*scale,p.c.text,pw/2-4)
                    @var cancel = control(s,i,"button","","Cancel",px,py+151*scale,pw/2,25*scale,-4)
                    cancel.datePart = "cancel"
                    @var save = control(s,i,"button","","Save",px+pw/2,py+151*scale,pw/2,25*scale,-5)
                    save.datePart = "save"
                end
            end
            return
        end
        if s.kind==="codetheme"
            @var names = ["Comment","Call","Keyword","Number","String","Punctuation"]
            @var colors = s.dark ? s.darkColors : s.light
            @var rowH = hh/5
            @var size = Math.min(12,rowH*0.7)
            p.rect(xx,yy,ww,hh,p.c.control)
            @var palettes = ["Light","Dark"]
            palettes.forEach((name,j)->begin
                @var left = xx+j*ww/2
                p.rect(left,yy,ww/2-1,rowH,s.dark===(j===1) ? p.c.selection : p.c.control)
                p.text(name,left+2,yy+rowH*0.7,size,p.c.text,ww/2-4)
                @var hit = control(s,i,"radio",name,name,left,yy,ww/2,rowH,j)
                hit.themePart = "palette"
                hit.checked = s.dark===(j===1)
                hit.group = s.key+"-palette"
            end)
            names.forEach((name,j)->begin
                @var left = xx+j*ww/6
                p.rect(left,yy+rowH,ww/6-1,rowH,colors[j])
                if s.selected===j
                    p.rect(left,yy+2*rowH-3,ww/6-1,3,0xffffff)
                    p.rect(left,yy+2*rowH-2,ww/6-1,1,0x000000)
                end
                p.text(name,left+2,yy+rowH*1.7,size,p.c.text,ww/6-4)
                @var hit = control(s,i,"radio",name,name,left,yy+rowH,ww/6,rowH,j+2)
                hit.themePart = "token"
                hit.checked = s.selected===j
                hit.group = s.key+"-token"
            end)
            @var channels = ["Red","Green","Blue"]
            channels.forEach((name,j)->begin
                @var value = Math.floor(colors[s.selected]/Math.pow(256,2-j))%256
                @var rowY = yy+(j+2)*rowH
                p.text(name+" "+String(value),xx+2,rowY+rowH*0.7,size,p.c.text,ww*0.2)
                p.rect(xx+ww*0.2,rowY+rowH*0.25,ww*0.65,rowH*0.5,p.c.border)
                p.rect(xx+ww*0.2,rowY+rowH*0.25,ww*0.65*value/255,rowH*0.5,p.c.link)
                @var hit = control(s,i,"slider",value,name,xx+ww*0.2,rowY,ww*0.65,rowH,j+8)
                hit.themePart = "channel"
                hit.channel = j
                hit.min = 0
                hit.max = 255
                hit.step = 1
                hit.current = value
                hit.valueText = String(value)
            end)
            p.text("Reset",xx+ww*0.86,yy+rowH*3.7,size,p.c.text,ww*0.14)
            @var reset = control(s,i,"button","","Reset theme",xx+ww*0.86,yy+rowH*3,ww*0.14,rowH,11)
            reset.themePart = "reset"
            return
        end
        if s.kind==="table"
            @var st = s.state
            @var header = 24
            @var rowHeight = s.rowHeight
            @var available = Math.max(0,hh-48)
            @var rows = Math.min(st.count,Math.ceil(available/rowHeight))
            @var lastStart = Math.max(1,st.count-Math.max(1,rows)+1)
            st.first_row = Math.min(st.first_row,lastStart)
            p.rect(xx,yy,ww,hh,p.c.white)
            p.rect(xx,yy,ww,24,p.c.control)
            s.counts.forEach((count,j)->begin
                @var left = xx+j*70
                if count===st.count
                    p.rect(left,yy,68,24,p.c.selection)
                end
                p.text(String(count),left+4,yy+17,12,p.c.text,64)
                @var hit = control(s,i,"button",count,"Show "+String(count)+" rows",left,yy,68,24,-3-j)
                hit.table = "count"
            end)
            @var reverseX = xx+s.counts.length*70
            p.text(st.reversed ? "Reverse ↑" : "Reverse ↓",reverseX+4,yy+17,12,p.c.text,90)
            @var reverse = control(s,i,"button","","Reverse rows",reverseX,yy,92,24,-1)
            reverse.table = "reverse"
            p.rect(xx,yy+24,ww,24,p.c.control)
            @var contentWidth = Math.max(0,ww-18)
            @var split = xx+contentWidth*st.width
            p.text(s.columns[0],xx+4,yy+41,12,p.c.text,Math.max(0,split-xx-8))
            p.text(s.columns[1],split+4,yy+41,12,p.c.text,Math.max(0,xx+contentWidth-split-8))
            p.rect(split-1,yy+24,2,Math.max(0,hh-24),p.c.border)
            @var resize = control(s,i,"slider",st.width,"Resize first column",split-6,yy+24,12,24,-2)
            resize.table = "resize"
            resize.tableLeft = xx
            resize.tableWidth = contentWidth
            resize.min = 15
            resize.max = 85
            resize.step = 1
            resize.current = Math.round(st.width*100)
            resize.valueText = String(resize.current)+"%"
            @var pos = st.first_row
            while pos<st.first_row+rows
                @var id = st.reversed ? st.count-pos+1 : pos
                @var rowY = yy+48+(pos-st.first_row)*rowHeight
                @var rowH = Math.min(rowHeight,yy+hh-rowY)
                if id===st.selected || pos%2===0
                    p.rect(xx,rowY,contentWidth,rowH,id===st.selected ? p.c.selection : p.c.control)
                end
                p.text(String(id),xx+4,rowY+Math.min(17,rowHeight*0.7),12,p.c.text,Math.max(0,split-xx-8))
                p.text(s.prefix+" "+String(id),split+4,rowY+Math.min(17,rowHeight*0.7),12,p.c.text,Math.max(0,xx+contentWidth-split-8))
                @var row = control(s,i,"button",id,"Select row "+String(id),xx,rowY,contentWidth,rowH,id)
                row.table = "row"
                row.rowId = id
                row.selected = id===st.selected
                row.visibleRows = rows
                pos = pos+1
            end
            @var scroll = control(s,i,"slider",st.first_row,"Scroll rows",xx+contentWidth,yy+48,18,available,-102)
            scroll.table = "scroll"
            scroll.min = 1
            scroll.max = lastStart
            scroll.step = 1
            scroll.current = st.first_row
            scroll.valueText = "Row "+String(st.first_row)+" of "+String(st.count)
            scroll.vertical = true
            p.rect(xx+contentWidth,yy+48,18,available,p.c.control)
            @var thumb = Math.min(available,Math.max(14,available*rows/st.count))
            @var scrollFraction = lastStart===1 ? 0 : (st.first_row-1)/(lastStart-1)
            p.rect(xx+contentWidth+3,yy+48+scrollFraction*(available-thumb),12,thumb,p.c.border)
            return
        end
        if s.kind==="code" && !s.text
            control(s,i,"output","",label,xx,yy,ww,hh,-1)
            return
        end
        @var px = Math.min(14,hh*((s.kind==="reveal" || s.kind==="code") ? 0.8 : 0.45))
        @var baseline = yy+hh/2+px*0.33
        p.rect(xx,yy,ww,hh,s.kind==="tab" && i===page ? p.c.selection : p.c.control)
        if s.kind==="link"
            @var anchor = p.link(s,xx+6,yy,Math.max(0,ww-12),hh,px)
            anchor.bodyIndex = i
            anchor.bodyChoice = -1
        elseif s.kind==="code"
            @var theme = specs[s.theme]
            @var dark = theme.kind==="codetheme" ? theme.dark : theme.text==="Dark"
            if s.text
                p.rect(xx,yy,ww,hh,dark ? 0x191f29 : 0xfafafa)
                @var offset = xx+6
                s.tokens.forEach(token->begin
                    @var ink = token.kind==="comment" ? (dark ? 0x87929e : 0x63766a) :
                        token.kind==="punctuation" ? (dark ? 0xc6cbd1 : 0x4e5962) :
                        token.kind==="keyword" ? (dark ? 0xc792ea : 0x7737a8) :
                        token.kind==="call" ? (dark ? 0x82aaff : 0x2359ad) :
                        token.kind==="string" ? (dark ? 0xc3e88d : 0x28732f) :
                        token.kind==="number" ? (dark ? 0xf78c6c : 0xa34a17) : (dark ? 0xe5e9ef : 0x202a33)
                    if theme.kind==="codetheme"
                        @var tokenIndex = ["comment","call","keyword","number","string","punctuation"].indexOf(token.kind)
                        if tokenIndex>=0
                            ink = (dark ? theme.darkColors : theme.light)[tokenIndex]
                        end
                    end
                    if token.text.trim()
                        p.code(token.text,offset,baseline,px,ink,Math.max(0,xx+ww-offset))
                    end
                    offset = offset+token.advance*px*p.fontScale/1600
                end)
            end
            control(s,i,"output",s.text,label,xx,yy,ww,hh,-1)
        elseif s.kind==="number"
            p.text("↔",xx+3,baseline,px,p.c.text,20)
            @var drag = control(s,i,"slider",s.number,label+" drag",xx,yy,Math.min(20,ww/4),hh,-2)
            drag.key = s.key+"-drag"
            drag.numericDrag = true
            drag.min = s.min
            drag.max = s.max
            drag.step = 1
            drag.current = s.number
            drag.valueText = String(s.number)
            p.text(s.text,xx+Math.min(20,ww/4)+4,baseline,px,p.c.text,Math.max(0,ww-Math.min(20,ww/4)-8))
            @var edit = control(s,i,"text",s.text,label+" value",xx+Math.min(20,ww/4),yy,Math.max(0,ww-Math.min(20,ww/4)),hh,-1)
            edit.numericText = true
            edit.anchor = s.anchor
            edit.caret = s.caret
        elseif s.kind==="slider"
            @var inset = Math.min(12,ww/6)
            @var span = Math.max(0,ww-2*inset)
            @var frac = s.index/(s.stops-1)
            p.rect(xx+inset,yy+hh/2-2,span,4,p.c.border)
            p.rect(xx+inset,yy+hh/2-2,span*frac,4,p.c.link)
            p.rect(xx+inset+span*frac-4,yy+hh/2-6,8,12,p.c.link)
            @var h = control(s,i,"slider",s.index,label,xx,yy,ww,hh,-1)
            h.min = 0
            h.max = s.stops-1
            h.step = 1
            h.current = s.index
            h.valueText = s.strings ? s.strings[s.index] : String(numeric(s,s.index))
            h.numericMin = numeric(s,0)
            h.numericMax = numeric(s,s.stops-1)
            h.numericValue = numeric(s,s.index)
        elseif s.kind==="choice"
            @var span = ww/s.options.length
            s.options.forEach((option,j)->begin
                @var sx = xx+j*span
                p.rect(sx,yy,Math.max(0,span-2),hh,s.text===option ? p.c.selection : p.c.control)
                p.text(option,sx+5,baseline,px,p.c.text,Math.max(0,span-10))
                @var h = control(s,i,"radio",option,option,sx,yy,span,hh,j)
                h.checked = s.text===option
                h.group = s.key
            end)
        elseif s.kind==="checkbox"
            @var side = Math.min(16,hh*0.6)
            p.rect(xx+5,yy+(hh-side)/2,side,side,p.c.white)
            if s.checked
                p.check(xx+5,yy+(hh-side)/2,side,p.c.text)
            end
            p.text(s.caption,xx+side+10,baseline,px,p.c.text,Math.max(0,ww-side-15))
            @var h = control(s,i,"checkbox",s.checked,s.caption,xx,yy,ww,hh,-1)
            h.checked = s.checked
        elseif s.kind==="swatch"
            @var channels = s.channels.map(k->numeric(specs[k],specs[k].index))
            @var color = channels[0]*65536+channels[1]*256+channels[2]
            p.rect(xx,yy,ww*0.45,hh,color)
            @var value = "#"+color.toString(16).padStart(6,"0").toUpperCase()
            p.text(value,xx+ww*0.48,baseline,px,p.c.text,ww*0.5)
            control(s,i,"output",value,label,xx,yy,ww,hh,-1)
        else
            @var value = s.kind==="button" ? s.caption : s.text
            p.text(value,xx+6,baseline,px,p.c.text,Math.max(0,ww-12))
            @var h = control(s,i,(s.kind==="label" || s.kind==="reveal") ? "output" : s.kind==="tab" ? "button" : s.kind,value,s.kind==="button" ? s.caption : label,xx,yy,ww,hh,-1)
            if s.kind==="text"
                h.textX = xx+6
                h.textBaseline = baseline
                h.textSize = px
                h.lineHeight = hh
                h.anchor = s.anchor
                h.caret = s.caret
            elseif s.kind==="tab"
                h.tab = true
                h.selected = i===page
            end
        end
    end)
    if dateOverlay
        dateOverlay()
    end
end

"""Mutate one window's panel and update only subscribed bound outputs."""
const desktop_body_action = Vellum.@browser (body,hit,fraction,text)->begin
    @var specs = body.widgets
    @var s = specs[hit.bodyIndex]
    if s.kind==="date"
        # The host applies the shared Gallery calendar transition before refreshing outputs.
    elseif s.kind==="codetheme"
        if hit.themePart==="palette"
            s.dark = hit.bodyChoice===1
        elseif hit.themePart==="token"
            s.selected = hit.bodyChoice-2
        elseif hit.themePart==="channel"
            @var colors = s.dark ? s.darkColors : s.light
            @var factor = Math.pow(256,2-hit.channel)
            @var old = Math.floor(colors[s.selected]/factor)%256
            @var value = Math.round(255*Math.max(0,Math.min(1,fraction)))
            colors[s.selected] = colors[s.selected]+(value-old)*factor
        elseif hit.themePart==="reset"
            if s.dark
                s.darkColors = s.darkDefault.slice()
            else
                s.light = s.lightDefault.slice()
            end
        end
        return
    end
    if s.kind==="table"
        @var st = s.state
        if hit.table==="count"
            st.count = Number(hit.value)
            if st.selected>st.count
                st.selected = nothing
            end
            st.first_row = Math.min(st.first_row,st.count)
        elseif hit.table==="reverse"
            st.reversed = !st.reversed
        elseif hit.table==="row"
            st.selected = hit.rowId
        elseif hit.table==="resize"
            st.width = 0.15+0.7*Math.max(0,Math.min(1,fraction))
        elseif hit.table==="scroll"
            st.first_row = Math.round(hit.min+Math.max(0,Math.min(1,fraction))*(hit.max-hit.min))
        elseif hit.table==="wheel"
            st.first_row = Math.max(1,Math.min(st.count,st.first_row+Number(text)))
        elseif hit.table==="touch"
            st.first_row = Math.max(1,Math.min(st.count,Number(text)))
        elseif hit.table==="keyboard"
            @var pos = st.reversed ? st.count-hit.rowId+1 : hit.rowId
            pos = text==="Home" ? 1 : text==="End" ? st.count :
                  text==="ArrowUp" ? Math.max(1,pos-1) : Math.min(st.count,pos+1)
            st.selected = st.reversed ? st.count-pos+1 : pos
            if pos<st.first_row
                st.first_row = pos
            elseif pos>=st.first_row+hit.visibleRows
                st.first_row = pos-hit.visibleRows+1
            end
        end
        return
    elseif s.kind==="tab"
        body.workspace.active = hit.bodyIndex
        return
    elseif s.kind==="number"
        if hit.kind==="slider"
            @var raw = Math.max(0,Math.min(1,fraction))*(s.max-s.min)
            @var lower = Math.floor(raw)
            s.number = s.min+(raw-lower===0.5 ? lower+lower%2 : Math.round(raw))
            s.text = String(s.number)
        else
            @var invalidNumber = @new RegExp("[^0-9]","g")
            @var clean = text.replace(invalidNumber,"")
            if clean!==text
                return
            end
            s.text = clean
            if clean
                s.number = Math.max(s.min,Math.min(s.max,Number(clean)))
                if Number(clean)>s.max
                    s.text = String(s.number)
                end
            end
        end
    elseif s.kind==="text"
        @var controlChars = @new RegExp("[\\u0000-\\u001f\\u007f-\\u009f\\u2028\\u2029]","g")
        s.text = text.replace(controlChars,"")
    elseif s.kind==="slider"
        @var raw = Math.max(0,Math.min(1,fraction))*(s.stops-1)
        @var lower = Math.floor(raw)
        s.index = raw-lower===0.5 ? lower+lower%2 : Math.round(raw)
    elseif s.kind==="choice"
        s.text = s.options[hit.bodyChoice]
    elseif s.kind==="checkbox"
        s.checked = !s.checked
    elseif s.kind==="link"
        s.count = s.count+1
    elseif s.kind==="button"
        if !s.enabled
            return
        end
        s.count = s.count+1
    end
    @var value = i->begin
        @var v = specs[i]
        if v.kind==="checkbox" || v.kind==="button" || v.kind==="link"
            return String(v.kind==="checkbox" ? v.checked : v.count)
        elseif v.kind==="number"
            return String(v.number)
        elseif v.kind==="slider"
            return v.strings ? v.strings[v.index] : String(v.numbers ? v.numbers[v.index] : v.first+v.index*v.step)
        end
        return v.text
    end
    @var refresh = source->source.dependents.forEach(i->begin
        @var output = specs[i]
        if output.kind==="label"
            output.text = output.parts.map(part->typeof(part)==="string" ? part : value(part)).join("")
        elseif output.kind==="reveal"
            output.text = specs[output.toggle].checked ? output.revealed : ""
        elseif output.kind==="code"
            output.text = output.toggle<0 || specs[output.toggle].checked ? output.source : ""
        end
    end)
    if s.kind==="button" && s.increment>=0
        @var target = specs[s.increment]
        if target.kind==="number"
            target.number = Math.min(target.max,target.number+1)
            target.text = String(target.number)
        else
            target.index = Math.min(target.stops-1,target.index+1)
        end
        refresh(target)
    end
    refresh(s)
end

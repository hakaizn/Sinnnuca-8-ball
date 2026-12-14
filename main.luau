-- Visionarios Dashboard: trajetorias em cadeia, tabelas e botao pequeno arrastavel.
-- Integracao automatica experimental: Beam/pecas brancas proximas da bola.
-- Nao validado no CRAZY 8 Ball. Nao modela forca, atrito, efeito ou habilidades.
-- Branco: inicio. Cor da bola: caminho dela. Azul: branca apos contato. Verde: impacto na tabela.
-- A logo abre/minimiza o painel; arraste o cabecalho para mover. X / Alt+X: encerra.
-- Creditos: hakai_ofc | https://discord.gg/VfN8WfdyN4
-- Calibracao manual disponivel no painel.

local Players = game:GetService("Players")
local Input = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer
assert(player, "Execute no cliente do Roblox.")
local playerGui = player:WaitForChild("PlayerGui")
local previous = playerGui:FindFirstChild("CN_Trajetoria")
if previous then previous:Destroy() end

local gui = Instance.new("ScreenGui")
gui.Name = "CN_Trajetoria"
gui.IgnoreGuiInset = true
gui.ResetOnSpawn = false
gui.DisplayOrder = 150
gui.Parent = playerGui
local icon = Instance.new("ImageButton")
icon.Name = "MoverOuAlternar"
icon.Size = UDim2.fromOffset(48,48)
icon.Position = UDim2.fromOffset(18,180)
icon.Image = ""
icon.ScaleType=Enum.ScaleType.Fit
icon.BackgroundColor3=Color3.fromRGB(12,12,14)
icon.BorderSizePixel = 0
icon.AutoButtonColor = false
icon.Parent = gui
local round = Instance.new("UICorner")
round.CornerRadius = UDim.new(0,7)
round.Parent = icon
local statusStroke=Instance.new("UIStroke")
statusStroke.Thickness=1.5
statusStroke.Color=Color3.fromRGB(185,130,25)
statusStroke.Parent=icon
local status = Instance.new("TextLabel")
status.Size = UDim2.fromOffset(245,45)
status.BackgroundColor3 = Color3.fromRGB(20,24,30)
status.BackgroundTransparency = 0.1
status.TextColor3 = Color3.new(1,1,1)
status.TextWrapped = true
status.TextSize = 12
status.Font = Enum.Font.Gotham
status.Visible = true
status.Parent = gui

local visuals = Instance.new("Folder")
visuals.Name = "CN_TrajetoriaVisual"
visuals.Parent = workspace
local connections, segments = {}, {}
local enabled, alive = true, true
local ball, guide = nil, nil
local guides, balls, characters, sceneBalls = {}, {}, {}, {}
local pinnedPath, pinnedBall = nil, nil
local lastScan, elapsed = -math.huge, 0
local MAX_DISTANCE = 80
local MAX_BOUNCES = 8
local WHITE = Color3.fromRGB(250,250,250)
local ORANGE = Color3.fromRGB(255,175,50)
local BLUE = Color3.fromRGB(70,190,255)
local OPTIONS={chain=true,ricochets=true,nativeAssist=true,arrows=true,impacts=true,colored=true,
    widthName="Original",widthFactor=1,transparency=8,profile="Equilibrado"}
local used = 0
local shown = 0
local MAX_SEGMENTS = 220
local REFRESH = 0.10 -- ate 10 previsoes/s; mira parada reutiliza a ultima.
local SIMULATION_BUDGET = 0.0015 -- 1,5 ms entre pontos de interrupcao.
local simulationDeadline = math.huge
local displayPlane = nil
local displayWidth,displayHeight=0.07,0.01
local guideAxes = setmetatable({}, {__mode="k"})
local sceneVersion = 0
local forceRevision = 0
local pendingPrediction = nil
local cachedSnapshot = nil
local nextMatch = 0
local cleanup
local closeButton=Instance.new("TextButton")
closeButton.Name="FecharScript"
closeButton.Visible=false
closeButton.Size=UDim2.fromOffset(20,20)
closeButton.Text="×"
closeButton.TextSize=17
closeButton.BackgroundColor3=Color3.fromRGB(110,40,50)
closeButton.TextColor3=Color3.new(1,1,1)
closeButton.BorderSizePixel=0
closeButton.Parent=gui

local function connect(signal, callback)
    local connection = signal:Connect(callback)
    table.insert(connections,connection)
    return connection
end
local statusUntil = 0
local function setStatus(text, ready, hold)
    if hold then statusUntil = os.clock()+hold
    elseif os.clock()<statusUntil then return end
    if status.Text~=text then status.Text=text end
    local nextColor = not enabled and Color3.fromRGB(75,80,90)
        or (ready and Color3.fromRGB(25,155,95) or Color3.fromRGB(185,130,25))
    if statusStroke.Color~=nextColor then statusStroke.Color=nextColor end
end
local function hideLines()
    for i=1,shown do segments[i].Transparency=1 end
    shown=0
end
local function finishDraw()
    for i=used+1,shown do segments[i].Transparency=1 end
    shown=used
end
local function draw(a,b,color,radius)
    if used>=MAX_SEGMENTS then return end
    if displayPlane then
        a=Vector3.new(a.X,displayPlane,a.Z)
        b=Vector3.new(b.X,displayPlane,b.Z)
    end
    local distance = (b-a).Magnitude
    if distance < 0.005 then return end
    used = used + 1
    local part = segments[used]
    if not part then
        part = Instance.new("Part")
        part.Name = "CN_Segmento"
        part.Anchored = true
        part.CanCollide = false
        part.CanTouch = false
        part.CanQuery = false
        part.CastShadow = false
        part.Material = Enum.Material.SmoothPlastic
        part.Parent = visuals
        segments[used] = part
    end
    part.Size = Vector3.new(displayWidth*OPTIONS.widthFactor,displayHeight,distance)
    part.CFrame = CFrame.lookAt((a+b)/2,b)
    part.Color = OPTIONS.colored and color or WHITE
    part.Transparency = OPTIONS.transparency/100
end
local function white(color)
    return color.R > 0.8 and color.G > 0.8 and color.B > 0.8
end
local function namedAim(object)
    local name = string.lower(object.Name .. " " .. (object.Parent and object.Parent.Name or ""))
    return string.find(name,"aim",1,true) or string.find(name,"guide",1,true)
        or string.find(name,"predict",1,true) or string.find(name,"trajectory",1,true)
        or string.find(name,"arrow",1,true)
end
local function inCharacter(object)
    for _, character in ipairs(characters) do
        if object:IsDescendantOf(character) then return true end
    end
    return false
end
local function ballShape(object)
    if not object:IsA("BasePart") then return false end
    local size = object.Size
    local minimum = math.min(size.X,size.Y,size.Z)
    local maximum = math.max(size.X,size.Y,size.Z)
    if minimum < 0.08 or maximum > 8 or maximum/minimum > 1.35 then return false end
    local name = string.lower(object.Name)
    return (object:IsA("Part") and object.Shape == Enum.PartType.Ball)
        or (object:IsA("MeshPart") and maximum/minimum < 1.15)
        or string.find(name,"ball",1,true) or string.find(name,"bola",1,true)
end
local function cueName(object)
    local name = string.lower(object.Name)
    return string.find(name,"cue",1,true) or string.find(name,"white",1,true)
        or string.find(name,"branca",1,true)
end
-- Indice incremental: visita inicial distribuida entre quadros, sem
-- workspace:GetDescendants em loop. Adicoes/remocoes atualizam os conjuntos.
local guideSet,ballSet={},{}
local queue,head={},1
local indexRoot=nil
local queued=setmetatable({}, {__mode="k"})
local function enqueue(object)
    if not queued[object] and not object:IsDescendantOf(visuals) then
        queued[object]=true
        queue[#queue+1]=object
    end
end
local function indexObject(object)
    if not object:IsDescendantOf(workspace) or object:IsDescendantOf(visuals) then return end
    if object:IsA("Beam") then
        if namedAim(object) or white(object.Color.Keypoints[1].Value) then guideSet[object]=true end
    elseif object:IsA("BasePart") then
        if ballShape(object) then
            if not ballSet[object] then sceneVersion=sceneVersion+1 end
            ballSet[object]=true
        end
        local size=object.Size
        local ratio=math.max(size.X,size.Y,size.Z)/math.max(math.min(size.X,size.Y,size.Z),0.001)
        if namedAim(object) or (ratio>5 and white(object.Color)) then guideSet[object]=true end
    end
end
local function pumpIndex()
    local preferred=workspace:FindFirstChild("ClientVisuals") or workspace
    if preferred~=indexRoot then
        guideSet,ballSet={},{}
        queue,head={},1
        queued=setmetatable({}, {__mode="k"})
        indexRoot=preferred
        enqueue(preferred)
        sceneVersion=sceneVersion+1
    end
    local deadline=os.clock()+0.0008
    local n=0
    while head<=#queue and n<80 do
        local object=queue[head]
        head=head+1;n=n+1
        if (object==workspace or object:IsDescendantOf(workspace)) and not object:IsDescendantOf(visuals) then
            indexObject(object)
            for _,child in ipairs(object:GetChildren()) do enqueue(child) end
        end
        if os.clock()>=deadline then break end
    end
    if head>#queue then queue,head={},1 end
end
connect(workspace.DescendantAdded,function(object)
    if indexRoot and (indexRoot==workspace or object:IsDescendantOf(indexRoot))
        and not object:IsDescendantOf(visuals) then
        enqueue(object)
    end
end)
connect(workspace.DescendantRemoving,function(object)
    if object==guide or ballSet[object] then sceneVersion=sceneVersion+1 end
    guideSet[object],ballSet[object],queued[object]=nil,nil,nil
end)
local function scan()
    guides,balls,characters,sceneBalls={},{},{},{}
    for _,other in ipairs(Players:GetPlayers()) do
        if other.Character then table.insert(characters,other.Character) end
    end
    for object in pairs(guideSet) do
        if object:IsDescendantOf(workspace) and not inCharacter(object) then table.insert(guides,object) end
    end
    local cv=workspace:FindFirstChild("ClientVisuals")
    local native=cv and cv:FindFirstChild("Guideline")
    if native then
        local left,right=native:FindFirstChild("LeftEdge"),native:FindFirstChild("RightEdge")
        if left and right then guides={left,right} end
    end
    for object in pairs(ballSet) do
        if object:IsDescendantOf(workspace) and not inCharacter(object) and object.Transparency<0.95 then
            table.insert(sceneBalls,object)
            if white(object.Color) or cueName(object) then table.insert(balls,object) end
        end
    end
end
local function guideEnds(object)
    if not object or not object:IsDescendantOf(workspace) then return nil end
    if object:IsA("Beam") then
        if not object.Enabled or not object.Attachment0 or not object.Attachment1 then return nil end
        local visible = false
        for _, key in ipairs(object.Transparency.Keypoints) do
            if key.Value < 0.95 then visible = true end
        end
        if not visible then return nil end
        return object.Attachment0.WorldPosition,object.Attachment1.WorldPosition
    end
    if object.Transparency >= 0.95 or object.LocalTransparencyModifier >= 0.95 then return nil end
    local size = object.Size
    local key=guideAxes[object]
    if not key then
        -- Eixos Z confirmados no diagnostico real das laterais do CRAZY 8 Ball.
        if object.Name=="LeftEdge" or object.Name=="RightEdge" then key="Z"
        else
            key="X"
            if size.Y>size.X then key="Y" end
            if size.Z>size[key] then key="Z" end
        end
        guideAxes[object]=key
    end
    local axis=key=="X" and object.CFrame.RightVector or key=="Y" and object.CFrame.UpVector or object.CFrame.LookVector
    local length=size[key]
    return object.Position-axis*length/2,object.Position+axis*length/2
end
local function pairScore(candidate,source)
    if not candidate or not candidate:IsDescendantOf(workspace) or candidate.Transparency >= 0.95 then return nil end
    local a,b = guideEnds(source)
    if not a or source == candidate then return nil end
    local diameter = math.max(candidate.Size.X,candidate.Size.Y,candidate.Size.Z)
    local center = candidate.Position
    local delta = b-a
    local length = delta.Magnitude
    local minimum=source==guide and 0.15 or 0.75
    if length <= diameter*minimum or length >= diameter*100 then return nil end
    if (b-center).Magnitude < (a-center).Magnitude then a,b = b,a end
    delta = b-a
    local near = (a-center).Magnitude
    local along = (center-a):Dot(delta.Unit)
    local sideways = (center-(a+delta.Unit*along)).Magnitude
    if near > diameter*1.25 or sideways > diameter*0.75
        or math.abs(a.Y-b.Y) > length*0.2
        or math.abs((a.Y+b.Y)/2-center.Y) > diameter*0.75 then return nil end
    return (namedAim(source) and 20 or 0)+(source:IsA("Beam") and 5 or 0)
        +(cueName(candidate) and 25 or 0)-near/diameter*45+math.min(length/diameter,12)*3
end
local function match()
    -- Uma escolha explicita nunca muda silenciosamente para outro segmento.
    if pinnedPath then
        if guide and guide:IsDescendantOf(workspace) and guide:GetFullName() == pinnedPath then
            ball=pairScore(pinnedBall,guide) and pinnedBall or nil
            return
        end
        local found = nil
        for _, source in ipairs(guides) do
            if source:GetFullName() == pinnedPath then
                if found then ball,guide = nil,nil; return end
                found = source
            end
        end
        guide=found
        ball=found and pairScore(pinnedBall,found) and pinnedBall or nil
        return
    end
    local clientVisuals=workspace:FindFirstChild("ClientVisuals")
    local native=clientVisuals and clientVisuals:FindFirstChild("Guideline")
    local left=native and native:FindFirstChild("LeftEdge")
    local right=native and native:FindFirstChild("RightEdge")
    if left and right then
        local bestScore,bestBall=-math.huge,nil
        for _,candidate in ipairs(balls) do
            local score=pairScore(candidate,left)
            if score and score>bestScore then bestScore,bestBall=score,candidate end
        end
        if bestBall then ball,guide=bestBall,left;return end
    end
    -- Mantem a referencia enquanto ela ainda e valida, evitando saltos de mira.
    if pairScore(ball,guide) then return end
    local bestScore = -math.huge
    local chosenBall,chosenGuide = nil,nil
    for _, candidate in ipairs(balls) do
        for _, source in ipairs(guides) do
            local score = pairScore(candidate,source)
            if score and score > bestScore then
                chosenBall,chosenGuide,bestScore = candidate,source,score
            end
        end
    end
    ball,guide = chosenBall,chosenGuide
end
local function selectGuideAtCursor()
    scan()
    local camera = workspace.CurrentCamera
    if not camera then return end
    local mouse = Input:GetMouseLocation()
    local closest,selected,selectedBall = 24,nil,nil
    for _, source in ipairs(guides) do
        local a,b = guideEnds(source)
        if a then
            local pa = camera:WorldToViewportPoint(a)
            local pb = camera:WorldToViewportPoint(b)
            if pa.Z > 0 and pb.Z > 0 then
                local x,y = Vector2.new(pa.X,pa.Y),Vector2.new(pb.X,pb.Y)
                local delta = y-x
                if delta.Magnitude > 2 then
                    local t = math.clamp((mouse-x):Dot(delta)/delta:Dot(delta),0,1)
                    local distance = (mouse-(x+delta*t)).Magnitude
                    if distance < closest then
                        local best = -math.huge
                        local cue = nil
                        for _, candidate in ipairs(balls) do
                            local score = pairScore(candidate,source)
                            if score and score > best then cue,best = candidate,score end
                        end
                        if cue then closest,selected,selectedBall = distance,source,cue end
                    end
                end
            end
        end
    end
    if selected then
        ball,guide = selectedBall,selected
        pinnedBall,pinnedPath = ball,guide:GetFullName()
        forceRevision=forceRevision+1
        setStatus("Guia fixado. A linha acompanha esta haste branca.",true,3)
        print("[CN] Guia fixado: " .. pinnedPath)
    else
        setStatus("Guia nao encontrado neste ponto. Use o diagnostico com a mira visivel.",false)
    end
end
local function horizontal(v)
    local flat = Vector3.new(v.X,0,v.Z)
    if flat.Magnitude < 0.000001 then return nil end
    return flat.Unit
end
local ZERO = Vector3.new(0,0,0)
local EPS = 0.00001
local MAX_EVENTS = 40
local MAX_BODIES = 24
local tableCorners, tablePockets = {}, {}
local calibratedEdges = nil

local function validateCorners(points)
    for i=1,4 do if not points[i] then return nil end end
    local area, turnSign = 0,nil
    for i=1,4 do
        local a,b,c = points[i],points[i%4+1],points[(i+1)%4+1]
        if (b-a).Magnitude < 0.01 then return nil end
        area = area+a.X*b.Z-b.X*a.Z
        local ab,bc = b-a,c-b
        local turn = ab.X*bc.Z-ab.Z*bc.X
        if math.abs(turn) < EPS then return nil end
        if turnSign and turn*turnSign <= 0 then return nil end
        turnSign = turn
    end
    if math.abs(area) < EPS then return nil end
    local edges = {}
    for i=1,4 do
        local a,b = points[i],points[i%4+1]
        local tangent = (b-a).Unit
        local normal = Vector3.new(-tangent.Z,0,tangent.X)*(area>0 and 1 or -1)
        edges[i] = {a=a,tangent=tangent,normal=normal,length=(b-a).Magnitude}
    end
    return edges
end
local function cursorOnTable()
    if not ball then return nil end
    local camera = workspace.CurrentCamera
    if not camera then return nil end
    local mouse = Input:GetMouseLocation()
    local ray = camera:ViewportPointToRay(mouse.X,mouse.Y)
    if math.abs(ray.Direction.Y) < EPS then return nil end
    local radius=math.min(ball.Size.X,ball.Size.Y,ball.Size.Z)/2
    local t=(ball.Position.Y-radius-ray.Origin.Y)/ray.Direction.Y
    if t<=0 then return nil end
    local point=ray.Origin+ray.Direction*t
    return Vector3.new(point.X,ball.Position.Y,point.Z)
end
local function markCorner(index)
    local point = cursorOnTable()
    if not point then setStatus("Prepare a mira antes de marcar a mesa.",false); return end
    tableCorners[index] = point
    forceRevision=forceRevision+1
    calibratedEdges = validateCorners(tableCorners)
    setStatus(calibratedEdges and "Quatro cantos marcados. Tabelas geometricas ativas."
        or ("Canto " .. index .. " marcado. Marque os quatro cantos em ordem ao redor da mesa."),false,3)
end
local function markPocket()
    local point = cursorOnTable()
    if not point then setStatus("Prepare a mira antes de marcar a cacapa.",false); return end
    local radius = math.min(ball.Size.X,ball.Size.Y,ball.Size.Z)/2
    table.insert(tablePockets,{p=point,r=radius*1.6})
    forceRevision=forceRevision+1
    setStatus("Cacapa marcada: " .. #tablePockets .. ". Use Limpar mesa para apagar.",false,3)
end
local function insideTable(position,radius)
    if not calibratedEdges then return true end
    for _, edge in ipairs(calibratedEdges) do
        if (position-edge.a):Dot(edge.normal) < -radius then return false end
    end
    return true
end
local function castParams()
    local excluded = {visuals,ball}
    for _, character in ipairs(characters) do table.insert(excluded,character) end
    for _, source in ipairs(guides) do table.insert(excluded,source) end
    for _, object in ipairs(sceneBalls) do table.insert(excluded,object) end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = excluded
    params.IgnoreWater = true
    return params
end

-- Tempo exato de encontro de dois discos em movimento no plano da mesa.
local function collisionTime(a,b,limit)
    if a.pocketed or b.pocketed then return nil end
    local delta = b.p-a.p
    local velocity = b.v-a.v
    local aa = velocity:Dot(velocity)
    if aa < EPS*EPS then return nil end
    local closing = delta:Dot(velocity)
    if closing >= -EPS then return nil end
    local radius = a.r+b.r
    local cc = delta:Dot(delta)-radius*radius
    if cc <= EPS then return 0 end
    local discriminant = closing*closing-aa*cc
    if discriminant < 0 then return nil end
    local t = (-closing-math.sqrt(discriminant))/aa
    if t >= -EPS and t <= limit then return math.max(0,t) end
    return nil
end
local function collide(a,b,normalHint)
    local normal = normalHint or horizontal(b.p-a.p)
    if not normal then return false end
    local closing = (a.v-b.v):Dot(normal)
    if closing <= EPS then return false end
    -- Massas iguais, choque elastico ideal; conserva momento e energia.
    local impulse = normal*closing
    a.v,b.v = a.v-impulse,b.v+impulse
    if a.cue then a.color = BLUE end
    if b.cue then b.color = BLUE end
    return true
end
local function calibratedWall(body,limit)
    if not calibratedEdges then return nil end
    local best = nil
    for _, edge in ipairs(calibratedEdges) do
        local speed = body.v:Dot(edge.normal)
        if speed < -EPS then
            local gap = (body.p-edge.a):Dot(edge.normal)-body.r
            local t = math.max(0,-gap/speed)
            if t <= limit and (not best or t<best.t) then
                local point = body.p+body.v*t-edge.normal*body.r
                local along = (point-edge.a):Dot(edge.tangent)
                local opening = false
                for _, pocket in ipairs(tablePockets) do
                    if (point-pocket.p).Magnitude < pocket.r+body.r then opening = true end
                end
                if along >= -EPS and along <= edge.length+EPS and not opening then
                    best = {t=t,kind="wall",normal=edge.normal}
                end
            end
        end
    end
    return best
end
local function pocketTime(body,limit)
    local best = nil
    for _, pocket in ipairs(tablePockets) do
        local delta = body.p-pocket.p
        local speed2 = body.v:Dot(body.v)
        if speed2 > EPS*EPS then
            local c = delta:Dot(delta)-pocket.r*pocket.r
            local b = delta:Dot(body.v)
            local discriminant = b*b-speed2*c
            local t = c<=0 and 0 or (discriminant>=0 and (-b-math.sqrt(discriminant))/speed2 or -1)
            if t >= 0 and t <= limit and (not best or t<best.t) then
                best = {t=t,kind="pocket"}
            end
        end
    end
    return best
end
local function worldWall(body,limit,params)
    local speed = body.v.Magnitude
    if speed < EPS then return nil end
    if calibratedEdges then return calibratedWall(body,limit) end
    local hit = workspace:Spherecast(body.p,body.r,body.v*limit,params)
    if not hit then return nil end
    local normal = horizontal(hit.Normal)
    local t = hit.Distance/speed
    if t > limit then return nil end
    if not normal or math.abs(hit.Normal.Y) > 0.4 then return {t=t,kind="stop"} end
    if body.v:Dot(normal) >= -EPS then return nil end
    return {t=t,kind="wall",normal=normal}
end
local function buildBodies(direction)
    local radius = math.min(ball.Size.X,ball.Size.Y,ball.Size.Z)/2
    local bodies = {{p=ball.Position,v=direction,r=radius,cue=true,color=WHITE,bounces=0}}
    local candidates = {}
    for _, object in ipairs(sceneBalls) do
        if object ~= ball and object:IsDescendantOf(workspace) and object.Transparency < 0.95 then
            local r = math.min(object.Size.X,object.Size.Y,object.Size.Z)/2
            local delta = object.Position-ball.Position
            if r>radius*0.5 and r<radius*1.5 and math.abs(delta.Y)<(radius+r)*0.45
                and delta.Magnitude<MAX_DISTANCE and insideTable(object.Position,r) then
                table.insert(candidates,{object=object,r=r,d=delta.Magnitude})
            end
        end
    end
    table.sort(candidates,function(a,b)
        if math.abs(a.d-b.d)>0.00001 then return a.d<b.d end
        local ap,bp=a.object.Position,b.object.Position
        if ap.X~=bp.X then return ap.X<bp.X end
        if ap.Z~=bp.Z then return ap.Z<bp.Z end
        return a.object:GetFullName()<b.object:GetFullName()
    end)
    for _, candidate in ipairs(candidates) do
        local duplicate = false
        for _, body in ipairs(bodies) do
            if (body.p-candidate.object.Position).Magnitude < math.min(body.r,candidate.r)*0.4 then
                duplicate = true
            end
        end
        if not duplicate and #bodies<MAX_BODIES then
            local color = candidate.object.Color
            if color.R+color.G+color.B < 0.5 then color=Color3.fromRGB(185,125,255) end
            if white(color) then color=ORANGE end
            table.insert(bodies,{p=Vector3.new(candidate.object.Position.X,ball.Position.Y,candidate.object.Position.Z),
                v=ZERO,r=candidate.r,color=color,bounces=0})
        end
    end
    return bodies
end
-- A dica nativa so e aceita no PRIMEIRO contato, na mesma bola e no
-- mesmo ponto da haste. Nao usamos ObjectStub como se fosse a mira da branca.
local function nativeContactNormal(a,b,hint)
    if not hint or not a.cue or b.cue then return nil end
    local radius=a.r+b.r
    local delta=horizontal(b.p-a.p)
    if not delta or (a.p-hint.contact).Magnitude>a.r*0.6 then return nil end
    local midpoint=(hint.a+hint.b)/2
    local offset=midpoint-b.p
    local flatOffset=Vector3.new(offset.X,0,offset.Z)
    if flatOffset.Magnitude>b.r*4 then return nil end
    local normal=hint.direction
    if normal:Dot(delta)<0 then normal=normal*(-1) end
    -- Uma seta perto de outra bola, um visual antigo ou um angulo totalmente
    -- diferente nao pode sobrescrever o choque calculado.
    if normal:Dot(delta)<0.94 then return nil end
    local lateral=flatOffset-normal*flatOffset:Dot(normal)
    if lateral.Magnitude>b.r*0.45 then return nil end
    if math.abs((b.p-a.p).Magnitude-radius)>a.r*0.3 then return nil end
    return normal
end
local function simulate(bodies,params,nativeHint)
    local operations=0
    local function checkpoint()
        operations=operations+1
        if operations%16==0 and os.clock()>=simulationDeadline then coroutine.yield() end
    end
    local paths,impacts = {},{}
    local stats = {balls=0,rails=0,pockets=0,truncated=false,wallDetected=calibratedEdges~=nil,nativeContact=false}
    local remaining = MAX_DISTANCE
    local function move(dt)
        if dt<=0 then return end
        for _, body in ipairs(bodies) do
            if body.wallCache then body.wallCache.t=math.max(0,body.wallCache.t-dt) end
            if body.v.Magnitude>EPS and not body.pocketed then
                local finish = body.p+body.v*dt
                local last = body.lastPath
                if last and last.color==body.color and (last.b-body.p).Magnitude<0.001
                    and horizontal(last.b-last.a) and horizontal(last.b-last.a):Dot(body.v.Unit)>0.99999 then
                    last.b=finish
                else
                    last={a=body.p,b=finish,color=body.color,r=body.r,body=body}
                    table.insert(paths,last)
                    body.lastPath=last
                end
                body.p=finish
            end
        end
    end
    for _=1,MAX_EVENTS do
        local best=nil
        local active=false
        for i,a in ipairs(bodies) do
            checkpoint()
            if a.v.Magnitude>EPS and not a.pocketed then
                active=true
                -- Uma bola com velocidade inalterada conserva a mesma proxima tabela.
                if not a.wallKnown then
                    a.wallCache=worldWall(a,remaining,params)
                    a.wallKnown=true
                end
                local wall=a.wallCache
                if wall then
                    if wall.kind=="wall" then stats.wallDetected=true end
                    if not best or wall.t<best.t then wall.a=a;best=wall end
                end
                local pocket=pocketTime(a,remaining)
                if pocket and (not best or pocket.t<=best.t) then pocket.a=a;best=pocket end
            end
            for j=i+1,#bodies do
                checkpoint()
                local t=collisionTime(a,bodies[j],best and best.t or remaining)
                if t and (not best or t<best.t) then best={t=t,kind="ball",a=a,b=bodies[j]} end
            end
        end
        if not active then return paths,impacts,stats end
        if not best then move(remaining);return paths,impacts,stats end
        local eventTime=best.t
        move(eventTime)
        remaining=remaining-eventTime
        if best.kind=="ball" then
            if not OPTIONS.chain and stats.balls>=1 then
                stats.truncated=true
                return paths,impacts,stats
            end
            local normalHint=nil
            if stats.balls==0 and OPTIONS.nativeAssist then
                normalHint=nativeContactNormal(best.a,best.b,nativeHint)
                if not normalHint then
                    normalHint=nativeContactNormal(best.b,best.a,nativeHint)
                    if normalHint then normalHint=normalHint*(-1) end
                end
            end
            if normalHint then stats.nativeContact=true end
            if collide(best.a,best.b,normalHint) then
                best.a.wallKnown,best.a.wallCache=false,nil
                best.b.wallKnown,best.b.wallCache=false,nil
                stats.balls=stats.balls+1
                local n=horizontal(best.b.p-best.a.p)
                table.insert(impacts,{p=best.a.p+n*best.a.r,r=best.a.r,color=ORANGE})
            end
        elseif best.kind=="wall" then
            best.a.wallKnown,best.a.wallCache=false,nil
            if OPTIONS.ricochets then
                best.a.v=best.a.v-best.normal*(2*best.a.v:Dot(best.normal))
            else best.a.v=ZERO end
            best.a.p=best.a.p+best.normal*0.0001
            best.a.bounces=best.a.bounces+1
            stats.rails=stats.rails+1
            table.insert(impacts,{p=best.a.p-best.normal*best.a.r,r=best.a.r,color=Color3.fromRGB(80,255,175)})
            if best.a.bounces>=MAX_BOUNCES then best.a.v=ZERO;stats.truncated=true end
        else
            best.a.wallKnown,best.a.wallCache=false,nil
            best.a.v=ZERO
            best.a.pocketed=best.kind=="pocket"
            if best.a.pocketed then stats.pockets=stats.pockets+1 end
        end
        if remaining<=EPS then return paths,impacts,stats end
    end
    stats.truncated=true
    return paths,impacts,stats
end
local function renderPrediction(bodies,paths,impacts,stats)
    for _, path in ipairs(paths) do draw(path.a,path.b,path.color,path.r) end
    -- Duas pequenas asas indicam o sentido no fim de cada caminho previsto.
    if OPTIONS.arrows then
    for _, body in ipairs(bodies) do
        local path=body.lastPath
        if path and (path.b-path.a).Magnitude>body.r then
            local direction=(path.b-path.a).Unit
            local side=Vector3.new(-direction.Z,0,direction.X)
            local length=body.r*0.8
            draw(path.b,path.b-direction*length+side*length*0.45,path.color,body.r)
            draw(path.b,path.b-direction*length-side*length*0.45,path.color,body.r)
        end
    end
    end
    if OPTIONS.impacts then
    for _, impact in ipairs(impacts) do
        local size=impact.r*0.3
        draw(impact.p-Vector3.new(size,0,0),impact.p+Vector3.new(size,0,0),impact.color,impact.r)
        draw(impact.p-Vector3.new(0,0,size),impact.p+Vector3.new(0,0,size),impact.color,impact.r)
    end
    end
    return stats
end


connect(Input.InputBegan,function(input,processed)
    if processed or Input:GetFocusedTextBox() then return end
    local alt=Input:IsKeyDown(Enum.KeyCode.LeftAlt) or Input:IsKeyDown(Enum.KeyCode.RightAlt)
    if alt and input.KeyCode==Enum.KeyCode.X then cleanup() end
end)

-- Dashboard Visionarios: navegacao lateral e controles essenciais.
local ACCENT=Color3.fromRGB(228,228,235)
local MUTED=Color3.fromRGB(135,137,151)
local PANEL_W,PANEL_H=580,480
local SERVER_LINK="https://discord.gg/VfN8WfdyN4"
local panel=Instance.new("Frame")
panel.Name="VisionariosDashboard"
panel.Size=UDim2.fromOffset(PANEL_W,PANEL_H)
panel.Position=UDim2.fromOffset(75,110)
panel.BackgroundColor3=Color3.fromRGB(15,16,20)
panel.BorderSizePixel=0;panel.Parent=gui
local panelScale=Instance.new("UIScale");panelScale.Parent=panel
local function round(parent,radius)
    local item=Instance.new("UICorner");item.CornerRadius=UDim.new(0,radius);item.Parent=parent
end
round(panel,14)
local outline=Instance.new("UIStroke");outline.Color=Color3.fromRGB(48,49,60);outline.Parent=panel
local function label(parent,text,size,position,fontSize)
    local item=Instance.new("TextLabel")
    item.BackgroundTransparency=1;item.TextColor3=ACCENT
    item.Font=Enum.Font.Gotham;item.TextSize=fontSize or 12
    item.TextXAlignment=Enum.TextXAlignment.Left;item.TextWrapped=true
    item.Size=size;item.Position=position;item.Text=text;item.Parent=parent
    return item
end
local function button(parent,text,size,position,callback)
    local item=Instance.new("TextButton")
    item.BackgroundColor3=Color3.fromRGB(35,37,46);item.TextColor3=ACCENT
    item.Font=Enum.Font.GothamMedium;item.TextSize=12;item.TextWrapped=true
    item.BorderSizePixel=0;item.Size=size;item.Position=position;item.Text=text;item.Parent=parent
    round(item,7);connect(item.Activated,callback);return item
end
local function line(parent,size,position)
    local item=Instance.new("Frame");item.Size=size;item.Position=position
    item.BackgroundColor3=Color3.fromRGB(38,40,49);item.BorderSizePixel=0;item.Parent=parent
end
local header=Instance.new("Frame");header.BackgroundTransparency=1
header.Size=UDim2.new(1,-95,0,72);header.Active=true;header.Parent=panel
local headerLogo=Instance.new("ImageLabel")
headerLogo.Name="LogoVisionarios";headerLogo.Size=UDim2.fromOffset(43,43)
headerLogo.Position=UDim2.fromOffset(20,15);headerLogo.BackgroundTransparency=1
headerLogo.ScaleType=Enum.ScaleType.Fit;headerLogo.Parent=header
local title=label(header,"VISIONARIOS",UDim2.fromOffset(250,24),UDim2.fromOffset(77,14),18)
title.Font=Enum.Font.GothamBlack
local subtitle=label(header,"SINUCA  /  PAINEL DE CONTROLE",UDim2.fromOffset(295,20),UDim2.fromOffset(78,39),9)
subtitle.TextColor3=MUTED
button(panel,"—",UDim2.fromOffset(30,30),UDim2.fromOffset(495,20),function()panel.Visible=false end)
button(panel,"×",UDim2.fromOffset(30,30),UDim2.fromOffset(533,20),function()cleanup()end)
line(panel,UDim2.new(1,-32,0,1),UDim2.fromOffset(16,72))
line(panel,UDim2.fromOffset(1,340),UDim2.fromOffset(158,87))
line(panel,UDim2.new(1,-32,0,1),UDim2.fromOffset(16,432))
local credit=label(panel,"CRIADO POR  hakai_ofc",UDim2.fromOffset(220,25),UDim2.fromOffset(20,442),10)
credit.TextColor3=MUTED
local panelStatus=label(panel,"Iniciando...",UDim2.fromOffset(315,31),UDim2.fromOffset(245,440),10)
panelStatus.TextXAlignment=Enum.TextXAlignment.Right;panelStatus.TextColor3=MUTED
connect(status:GetPropertyChangedSignal("Text"),function()panelStatus.Text=status.Text end)
panelStatus.Text=status.Text
local pages,tabs={},{}
local function selectTab(name)
    for key,page in pairs(pages)do
        page.Visible=key==name
        tabs[key].BackgroundColor3=key==name and Color3.fromRGB(55,57,69) or Color3.fromRGB(21,22,28)
        tabs[key].TextColor3=key==name and Color3.new(1,1,1) or MUTED
    end
end
local function page(name,index,heading,description)
    tabs[name]=button(panel,name,UDim2.fromOffset(126,38),UDim2.fromOffset(19,91+(index-1)*47),function()selectTab(name)end)
    local frame=Instance.new("ScrollingFrame")
    frame.Position=UDim2.fromOffset(176,89);frame.Size=UDim2.fromOffset(387,329)
    frame.BackgroundTransparency=1;frame.BorderSizePixel=0;frame.ScrollBarThickness=2
    frame.ScrollBarImageColor3=MUTED;frame.CanvasSize=UDim2.new();frame.AutomaticCanvasSize=Enum.AutomaticSize.Y
    frame.Parent=panel
    local layout=Instance.new("UIListLayout");layout.Padding=UDim.new(0,9)
    layout.SortOrder=Enum.SortOrder.LayoutOrder;layout.Parent=frame
    local intro=Instance.new("Frame");intro.BackgroundTransparency=1;intro.Size=UDim2.new(1,-6,0,62);intro.Parent=frame
    local headingLabel=label(intro,heading,UDim2.new(1,0,0,25),UDim2.fromOffset(0,0),18)
    headingLabel.Font=Enum.Font.GothamBold
    local desc=label(intro,description,UDim2.new(1,0,0,33),UDim2.fromOffset(0,28),11);desc.TextColor3=MUTED
    pages[name]=frame;return frame
end
local function row(parent,text,height)
    local frame=Instance.new("Frame");frame.BackgroundColor3=Color3.fromRGB(23,25,32)
    frame.BorderSizePixel=0;frame.Size=UDim2.new(1,-6,0,height or 52);frame.Parent=parent;round(frame,8)
    label(frame,text,UDim2.new(1,-147,1,-8),UDim2.fromOffset(12,4),12)
    return frame
end
local function invalidate()
    forceRevision=forceRevision+1;pendingPrediction,cachedSnapshot=nil,nil;elapsed=REFRESH;hideLines()
end
local refreshControls={}
local function toggle(parent,text,getter,setter)
    local frame=row(parent,text);local item
    local function refresh()
        item.Text=getter() and "ATIVO" or "DESATIVADO"
        item.BackgroundColor3=getter() and Color3.fromRGB(66,69,82) or Color3.fromRGB(31,33,42)
    end
    item=button(frame,"",UDim2.fromOffset(117,30),UDim2.new(1,-129,0,11),function()setter(not getter());invalidate();refresh()end)
    table.insert(refreshControls,refresh);refresh()
end
local function choice(parent,text,values,getter,setter)
    local frame=row(parent,text);local item
    local function refresh()item.Text=tostring(getter())end
    item=button(frame,"",UDim2.fromOffset(117,30),UDim2.new(1,-129,0,11),function()
        local index=1;for i,value in ipairs(values)do if value==getter()then index=i%#values+1 end end
        setter(values[index]);invalidate();refresh()
    end)
    table.insert(refreshControls,refresh);refresh()
end
local captureToken=0
local function capture(description,callback)
    captureToken=captureToken+1;local token=captureToken;panel.Visible=false;status.Visible=true
    local function tick(seconds)
        if not alive or token~=captureToken then return end
        if seconds==0 then callback();panel.Visible=true;panelStatus.Text=status.Text;return end
        setStatus(description.." | "..seconds.."s",false,1.1)
        task.delay(1,function()tick(seconds-1)end)
    end
    tick(5)
end
local overview=page("Visao geral",1,"Sua mira, no controle","Ative a previsao e escolha o equilibrio entre detalhes e desempenho.")
toggle(overview,"Previsao de trajetoria",function()return enabled end,function(v)enabled=v;setStatus(v and "Previsao ligada"or"Previsao desligada",false,.01)end)
toggle(overview,"Ricochetes nas tabelas",function()return OPTIONS.ricochets end,function(v)OPTIONS.ricochets=v end)
choice(overview,"Perfil de desempenho",{"Leve","Equilibrado","Detalhado"},function()return OPTIONS.profile end,function(v)
    OPTIONS.profile=v
    local p=({Leve={.15,.001,24},Equilibrado={.10,.0015,40},Detalhado={.075,.002,60}})[v]
    REFRESH,SIMULATION_BUDGET,MAX_EVENTS=p[1],p[2],p[3]
end)
choice(overview,"Maximo de ricochetes",{1,2,4,8},function()return MAX_BOUNCES end,function(v)MAX_BOUNCES=v end)
local visual=page("Aparencia",2,"Linhas mais claras","Personalize a leitura da trajetoria sem alterar a direcao da mira.")
choice(visual,"Grossura da linha",{"Fina","Original","Grossa"},function()return OPTIONS.widthName end,function(v)
    OPTIONS.widthName=v;OPTIONS.widthFactor=({Fina=.65,Original=1,Grossa=1.6})[v]
end)
choice(visual,"Transparencia",{8,20,40,60},function()return OPTIONS.transparency end,function(v)OPTIONS.transparency=v end)
toggle(visual,"Cores por bola",function()return OPTIONS.colored end,function(v)OPTIONS.colored=v end)
toggle(visual,"Marcas de impacto",function()return OPTIONS.impacts end,function(v)OPTIONS.impacts=v end)
local mesa=page("Calibracao",3,"Ajustar a mesa","Use quando a mira ou as tabelas nao forem reconhecidas. Cada marcacao aguarda cinco segundos.")
local aimRow=row(mesa,"Selecionar mira branca")
button(aimRow,"Selecionar",UDim2.fromOffset(117,30),UDim2.new(1,-129,0,11),function()capture("Aponte para a haste branca",selectGuideAtCursor)end)
local grid=Instance.new("Frame");grid.Size=UDim2.new(1,-6,0,90);grid.BackgroundTransparency=1;grid.Parent=mesa
for i=1,4 do
    local index=i
    button(grid,"Canto "..i,UDim2.new(.5,-4,0,39),UDim2.new((i-1)%2*.5,(i-1)%2*4,0,math.floor((i-1)/2)*47),function()
        capture("Aponte para o canto "..index,function()markCorner(index)end)
    end)
end
local pocketRow=row(mesa,"Registrar cacapa")
button(pocketRow,"Selecionar",UDim2.fromOffset(117,30),UDim2.new(1,-129,0,11),function()capture("Aponte para a entrada da cacapa",markPocket)end)
local clearRow=row(mesa,"Apagar marcacoes")
button(clearRow,"Limpar mesa",UDim2.fromOffset(117,30),UDim2.new(1,-129,0,11),function()
    tableCorners,tablePockets,calibratedEdges={},{},nil
    pinnedPath,pinnedBall,guide,ball=nil,nil,nil,nil;nextMatch=0;lastScan=-math.huge
    invalidate();setStatus("Marcacoes apagadas; deteccao automatica ativa",false,2)
end)
local community=page("Comunidade",4,"Feito por hakai_ofc","Visionarios — desenvolvimento e novidades da comunidade.")
local author=row(community,"CREDITOS",78)
author:FindFirstChildOfClass("TextLabel").Size=UDim2.new(1,-24,0,23)
local authorName=label(author,"hakai_ofc",UDim2.new(1,-24,0,30),UDim2.fromOffset(12,32),20)
authorName.Font=Enum.Font.GothamBold
local serverCard=row(community,"SERVIDOR DO DISCORD",118)
serverCard:FindFirstChildOfClass("TextLabel").Size=UDim2.new(1,-24,0,26)
local invite=Instance.new("TextBox")
invite.Size=UDim2.new(1,-24,0,30);invite.Position=UDim2.fromOffset(12,30)
invite.BackgroundTransparency=1;invite.TextColor3=ACCENT;invite.Font=Enum.Font.Gotham
invite.TextSize=12;invite.TextXAlignment=Enum.TextXAlignment.Left
invite.ClearTextOnFocus=false;invite.TextEditable=false;invite.Text=SERVER_LINK;invite.Parent=serverCard
local copyButton
copyButton=button(serverCard,"Copiar convite",UDim2.new(1,-24,0,32),UDim2.fromOffset(12,74),function()
    local copied=type(setclipboard)=="function" and pcall(setclipboard,SERVER_LINK)
    if copied then copyButton.Text="Convite copiado"
    else invite.TextEditable=true;invite:CaptureFocus();invite.SelectionStart=1;invite.CursorPosition=#SERVER_LINK+1;copyButton.Text="Use Ctrl+C" end
end)
local note=row(community,"A previsao e uma estimativa geometrica. A precisao depende da mira, da mesa e da fisica do jogo.",74)
note:FindFirstChildOfClass("TextLabel").Size=UDim2.new(1,-24,1,-8)

-- Imagem original em cache no workspace de arquivos do executor.
-- ImageButton nao aceita URL externa diretamente; getcustomasset registra o PNG.
task.spawn(function()
    local ok,err=pcall(function()
        if type(getcustomasset)~="function" or type(writefile)~="function" then
            error("O executor precisa de getcustomasset e writefile para carregar a logo.")
        end
        local file="visionarios_logo_c166a371_v1.png"
        local cached=type(isfile)=="function" and isfile(file)
        if cached and type(readfile)=="function" then
            local bytes=readfile(file)
            cached=bytes:sub(1,8)=="\137PNG\r\n\26\n"
        end
        if not cached then
            local bytes=game:HttpGet("https://raw.githubusercontent.com/hakaizn/Sinnnuca-8-ball/main/assets/visionarios.png")
            if not alive then return end
            assert(bytes:sub(1,8)=="\137PNG\r\n\26\n","Download da logo nao retornou um PNG valido.")
            writefile(file,bytes)
        end
        if not alive then return end
        local asset=getcustomasset(file)
        assert(type(asset)=="string" and #asset>0,"Registro da logo falhou.")
        icon.Image=asset
        headerLogo.Image=asset
    end)
    if not ok and alive then warn("[VISIONARIOS] "..tostring(err)) end
end)



selectTab("Visao geral")
local movingPanel,dragPoint,panelOrigin=false,nil,nil
connect(header.InputBegan,function(input)
    if input.UserInputType==Enum.UserInputType.MouseButton1 then movingPanel=true;dragPoint=Vector2.new(input.Position.X,input.Position.Y);panelOrigin=panel.AbsolutePosition end
end)
connect(Input.InputChanged,function(input)
    if movingPanel and input.UserInputType==Enum.UserInputType.MouseMovement then
        local delta=Vector2.new(input.Position.X,input.Position.Y)-dragPoint
        local viewport=workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1920,1080)
        local position=panelOrigin+delta
        panel.Position=UDim2.fromOffset(math.clamp(position.X,0,math.max(0,viewport.X-panel.AbsoluteSize.X)),math.clamp(position.Y,0,math.max(0,viewport.Y-panel.AbsoluteSize.Y)))
    end
end)
connect(Input.InputEnded,function(input)if input.UserInputType==Enum.UserInputType.MouseButton1 then movingPanel=false end end)
local previousViewport=nil
connect(RunService.Heartbeat,function()
    local viewport=workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1920,1080)
    if viewport~=previousViewport then
        previousViewport=viewport
        local scale=math.clamp(math.min(viewport.X/(PANEL_W+30),viewport.Y/(PANEL_H+30)),.5,1)
        panelScale.Scale=scale;local position=panel.AbsolutePosition
        panel.Position=UDim2.fromOffset(math.clamp(position.X,0,math.max(0,viewport.X-PANEL_W*scale)),math.clamp(position.Y,0,math.max(0,viewport.Y-PANEL_H*scale)))
    end
end)

local dragging,dragOrigin,iconOrigin = false,nil,nil
local moved = false
connect(icon.InputBegan,function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging,moved = true,false
        dragOrigin = Vector2.new(input.Position.X,input.Position.Y)
        iconOrigin = icon.AbsolutePosition
    end
end)
connect(Input.InputChanged,function(input)
    if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
        local delta = Vector2.new(input.Position.X,input.Position.Y)-dragOrigin
        if delta.Magnitude > 6 then moved = true end
        if moved then
            local viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1920,1080)
            local position = iconOrigin+delta
            icon.Position = UDim2.fromOffset(math.clamp(position.X,0,math.max(0,viewport.X-48)),
                math.clamp(position.Y,0,math.max(0,viewport.Y-48)))
        end
    end
end)
connect(Input.InputEnded,function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
end)
connect(icon.Activated,function()
    if moved then return end
    panel.Visible=not panel.Visible
    for _,refresh in ipairs(refreshControls)do refresh()end
end)
connect(icon.MouseButton2Click,function() status.Visible = not status.Visible end)
connect(icon.MouseEnter,function() status.Visible = true end)
connect(icon.MouseLeave,function() status.Visible = false end)
local function nativeStroke(source)
    local parent=source.Parent
    local stroke=parent and parent.Name=="Guideline" and parent:FindFirstChild("ObjectStub") or nil
    if not stroke or not stroke:IsA("BasePart") or stroke.Transparency>=0.95 then stroke=source end
    if not stroke:IsA("BasePart") then
        if stroke:IsA("Beam") then
            return math.clamp((stroke.Width0+stroke.Width1)/2,0.01,0.5),0.01
        end
        return 0.07,0.01
    end
    local size=stroke.Size
    local key=guideAxes[stroke]
    if not key then
        key="X"
        if size.Y>size.X then key="Y" end
        if size.Z>size[key] then key="Z" end
        guideAxes[stroke]=key
    end
    local w,h
    if key=="X" then w,h=size.Y,size.Z
    elseif key=="Y" then w,h=size.X,size.Z
    else w,h=size.X,size.Y end
    return math.clamp(math.max(w,h),0.01,0.5),math.clamp(math.min(w,h),0.005,0.1)
end
local function getPose()
    local a,b=guideEnds(guide)
    if not a or not ball or not ball:IsDescendantOf(workspace) then return nil end
    if guide.Parent and guide.Parent.Name=="Guideline" and (guide.Name=="LeftEdge" or guide.Name=="RightEdge") then
        local other=guide.Parent:FindFirstChild(guide.Name=="LeftEdge" and "RightEdge" or "LeftEdge")
        local c,d=guideEnds(other)
        if not c then return nil end
        local axis,otherAxis=horizontal(b-a),horizontal(d-c)
        if not axis or not otherAxis or math.abs(axis:Dot(otherAxis))<0.9999 then return nil end
        if axis:Dot(otherAxis)<0 then c,d=d,c end
        a,b=(a+c)/2,(b+d)/2
    end
    local direction=horizontal(b-a)
    if not direction then return nil end
    local projection=((a+b)/2-ball.Position):Dot(direction)
    if math.abs(projection)<0.001 then return nil end
    if projection<0 then direction=direction*(-1) end
    -- Desenha no mesmo plano visual das laterais; calculo fisico permanece no centro da bola.
    local width,height=nativeStroke(guide)
    local outgoing=nil
    if guide.Parent and guide.Parent.Name=="Guideline" then
        local stub=guide.Parent:FindFirstChild("ObjectStub")
        if stub then
            -- ObjectStub usa eixo Z no diagnostico do jogo; nao alterna para largura.
            guideAxes[stub]="Z"
            local c,d=guideEnds(stub)
            local nativeDirection=c and horizontal(d-c)
            if nativeDirection and (d-c).Magnitude>0.02 then
                local far=(a-ball.Position).Magnitude>(b-ball.Position).Magnitude and a or b
                outgoing={a=Vector3.new(c.X,ball.Position.Y,c.Z),
                    b=Vector3.new(d.X,ball.Position.Y,d.Z),direction=nativeDirection,
                    contact=Vector3.new(far.X,ball.Position.Y,far.Z)}
            end
        end
    end
    return {source=guide,cue=ball,center=ball.Position,direction=direction,plane=(a.Y+b.Y)/2+0.003,
        width=width,height=height,outgoing=outgoing}
end
local function sameNativeHint(a,b)
    if not a or not b then return a==b end
    return (a.a-b.a).Magnitude<0.002 and (a.b-b.b).Magnitude<0.002
        and (a.contact-b.contact).Magnitude<0.002
end
local function samePose(a,b)
    return a and b and a.source==b.source and a.cue==b.cue
        and (a.center-b.center).Magnitude<0.002
        and a.direction:Dot(b.direction)>0.9999996 and math.abs(a.plane-b.plane)<0.002
        and a.width==b.width and a.height==b.height and sameNativeHint(a.outgoing,b.outgoing)
end
local function snapshot(pose,bodies)
    local copy={pose=pose,revision=forceRevision,version=sceneVersion,positions={},radii={}}
    for i,body in ipairs(bodies) do copy.positions[i]=body.p;copy.radii[i]=body.r end
    return copy
end
local function sameSnapshot(a,b)
    if not a or not b or a.revision~=b.revision or a.version~=b.version or not samePose(a.pose,b.pose)
        or #a.positions~=#b.positions then return false end
    for i,p in ipairs(a.positions) do
        if (p-b.positions[i]).Magnitude>0.002 or math.abs(a.radii[i]-b.radii[i])>0.0001 then return false end
    end
    return true
end
local function fail(text)
    hideLines()
    pendingPrediction,cachedSnapshot=nil,nil
    setStatus(text,false)
end
cleanup=function()
    if not alive then return end
    alive=false
    pendingPrediction,cachedSnapshot=nil,nil
    for _,connection in ipairs(connections) do connection:Disconnect() end
    table.clear(connections)
    visuals:Destroy()
    if gui.Parent then gui:Destroy() end
end
connect(closeButton.Activated,cleanup)
connect(gui.Destroying,cleanup)

local lastIconPosition,lastViewport=nil,nil
connect(RunService.Heartbeat,function(delta)
    if not alive then return end
    local position=icon.AbsolutePosition
    local camera=workspace.CurrentCamera
    local viewport=camera and camera.ViewportSize or Vector2.new(1920,1080)
    if position~=lastIconPosition or viewport~=lastViewport then
        lastIconPosition,lastViewport=position,viewport
        local closeX=math.clamp(position.X+50,0,math.max(0,viewport.X-20))
        closeButton.Position=UDim2.fromOffset(closeX,position.Y)
        local labelX=position.X+76
        if labelX+245>viewport.X then labelX=math.max(0,position.X-251) end
        status.Position=UDim2.fromOffset(labelX,math.clamp(position.Y,0,math.max(0,viewport.Y-45)))
    end
    if not enabled then return end
    pumpIndex()
    local now=os.clock()
    if now-lastScan>1 or lastScan==-math.huge then scan();lastScan=now end
    if not ball or not guide or not pairScore(ball,guide) then
        if now>=nextMatch then match();nextMatch=now+0.25 end
    end
    if not ball or not guide or not pairScore(ball,guide) then
        fail("Mira nao identificada. Prepare a tacada ou use Calibracao > Selecionar mira.");return
    end
    local pose=getPose()
    if not pose then fail("Aguardando a mira branca valida");return end
    if ball.AssemblyLinearVelocity.Magnitude>0.2 then fail("Aguardando a bola parar");return end
    elapsed=elapsed+delta
    if pendingPrediction and not samePose(pendingPrediction.snapshot.pose,pose) then
        pendingPrediction=nil;hideLines()
    end
    if cachedSnapshot and not samePose(cachedSnapshot.pose,pose) then hideLines() end
    -- Quando a simulacao leva varios quadros, descarta se a cena mudou.
    if pendingPrediction and (elapsed>=REFRESH or pendingPrediction.snapshot.revision~=forceRevision
        or pendingPrediction.snapshot.version~=sceneVersion) then
        elapsed=0
        local check=snapshot(pose,buildBodies(pose.direction))
        if not sameSnapshot(pendingPrediction.snapshot,check) then pendingPrediction=nil;hideLines() end
    end
    if not pendingPrediction and elapsed>=REFRESH then
        elapsed=0
        local bodies=buildBodies(pose.direction)
        local snap=snapshot(pose,bodies)
        if not sameSnapshot(cachedSnapshot,snap) then
            local params=castParams()
            pendingPrediction={snapshot=snap,bodies=bodies,thread=coroutine.create(function()
                return simulate(bodies,params,pose.outgoing)
            end)}
        end
    end
    if pendingPrediction then
        local pending=pendingPrediction
        simulationDeadline=os.clock()+SIMULATION_BUDGET
        local ok,paths,impacts,stats=coroutine.resume(pending.thread)
        if not ok then
            fail("Falha no calculo; confira o console.")
            if not gui:GetAttribute("ErroMostrado") then gui:SetAttribute("ErroMostrado",true);warn("[CN] "..tostring(paths)) end
        elseif coroutine.status(pending.thread)=="dead" then
            pendingPrediction=nil
            if samePose(pending.snapshot.pose,pose) then
                used=0;displayPlane=pose.plane
                displayWidth,displayHeight=pose.width,pose.height
                local drawn,drawError=pcall(renderPrediction,pending.bodies,paths,impacts,stats)
                if drawn then
                    finishDraw()
                    cachedSnapshot=pending.snapshot
                    setStatus(string.format("Lite | %d contatos | %d tabelas%s%s",stats.balls,stats.rails,
                        stats.nativeContact and " | saida nativa" or " | saida estimada",
                        stats.truncated and " | limite" or ""),stats.wallDetected)
                else
                    -- Inclui tambem as pecas novas, antes de fechar o quadro.
                    shown=math.max(shown,used)
                    fail("Falha ao desenhar; confira o console.")
                    if not gui:GetAttribute("ErroDesenho") then gui:SetAttribute("ErroDesenho",true);warn("[CN] "..tostring(drawError)) end
                end
            end
        end
    end
end)

setStatus("Buscando bola e seta branca...",false)

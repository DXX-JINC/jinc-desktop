// Original artwork for jinc desktop. AGPL-3.0-only. Run from the project root.
// Compile with the .NET Framework csc.exe /r:System.Drawing.dll tools\DrawAssets.cs
using System;
using System.IO;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
static class DrawAssets {
    static Color Hex(string h) {return ColorTranslator.FromHtml("#"+h);}
    static void Box(Graphics g,Color c,float x,float y,float w,float h,float r) {
        using(var q=new GraphicsPath()) using(var b=new SolidBrush(c)) {
            float d=2*r;
            q.AddArc(x,y,d,d,180,90);q.AddArc(x+w-d,y,d,d,270,90);
            q.AddArc(x+w-d,y+h-d,d,d,0,90);q.AddArc(x,y+h-d,d,d,90,90);
            q.CloseFigure();g.FillPath(b,q);
        }
    }
    static void Tile(string name,string col,int k) {
        using(var b=new Bitmap(256,256)) using(var g=Graphics.FromImage(b))
        using(var pen=new Pen(Color.White,13)){
            g.SmoothingMode=SmoothingMode.AntiAlias;
            pen.StartCap=pen.EndCap=LineCap.Round;pen.LineJoin=LineJoin.Round;
            var c=Hex(col);
            Box(g,c,3,3,250,250,59);
            Box(g,Color.FromArgb(26,255,255,255),13,13,230,112,50);
            switch(k) {
            case 0: // conversation
                g.DrawPolygon(pen,new Point[]{new Point(55,72),new Point(201,72),new Point(201,162),new Point(125,162),new Point(84,197),new Point(84,162),new Point(55,162)});
                for(int i=0;i<3;i++)g.FillEllipse(Brushes.White,87+32*i,108,17,17); break;
            case 1: // audio
                for(int i=0;i<5;i++){int h=new[]{21,52,72,37,23}[i];g.DrawLine(pen,60+i*34,128-h,60+i*34,128+h);}break;
            case 2: // storage
                g.DrawPolygon(pen,new Point[]{new Point(56,151),new Point(77,72),new Point(179,72),new Point(200,151),new Point(200,184),new Point(56,184)});
                g.DrawLine(pen,61,148,195,148);g.FillEllipse(Brushes.White,160,158,16,16);break;
            case 3: // account
                g.DrawEllipse(pen,95,57,66,66);g.DrawArc(pen,64,143,128,96,184,172);break;
            case 4: // calendar
                g.DrawRectangle(pen,62,72,132,116);g.DrawLine(pen,65,108,191,108);
                for(int i=0;i<2;i++)g.DrawLine(pen,94+68*i,55,94+68*i,82);
                Box(g,Color.White,88,130,32,32,6);break;
            case 5: // mail
                g.DrawRectangle(pen,53,79,150,98);g.DrawLines(pen,new Point[]{new Point(55,82),new Point(128,139),new Point(201,82)});break;
            case 6: // terminal
                g.DrawLines(pen,new Point[]{new Point(62,78),new Point(109,123),new Point(62,168)});g.DrawLine(pen,127,175,193,175);break;
            case 7:
                g.DrawEllipse(pen,80,66,28,28);g.DrawLines(pen,new Point[]{new Point(49,182),new Point(106,125),new Point(129,146),new Point(163,98),new Point(208,182),new Point(49,182)});break;
            default:
                g.DrawRectangle(pen,70,53,116,150);for(int i=0;i<3;i++)g.DrawLine(pen,97,94+i*33,157-i*9,94+i*33);break;
            }
            var file="assets/"+name;
            if(name.EndsWith(".ico")){
                using(var buf=new MemoryStream())using(var w=new BinaryWriter(File.Create(file))){
                    b.Save(buf,ImageFormat.Png);
                    w.Write(new byte[]{0,0,1,0,1,0,0,0,0,0,1,0,32,0});w.Write((int)buf.Length);w.Write(22);w.Write(buf.ToArray());
                }
            }else b.Save(file+".png",ImageFormat.Png);
        }
    }
    static void Window(int k,string col){
        using(var b=new Bitmap(1280,800))using(var g=Graphics.FromImage(b)){
            g.SmoothingMode=SmoothingMode.AntiAlias;
            bool dark=k==4;var c=Hex(col);var grey=Hex(dark?"415872":"DDE6F2");
            Box(g,Hex(dark?"142034":"F8FAFE"),0,0,1280,800,36);
            Box(g,grey,25,22,1230,69,24);
            for(int i=0;i<3;i++)Box(g,i==0?c:Color.White,53+38*i,45,22,22,11);
            Box(g,Hex(dark?"1F3049":"EAF0F9"),25,112,300,660,24);
            for(int i=0;i<8;i++)Box(g,i==k?c:grey,46,149+i*71,i==k?251:177,34,13);
            if(k==2||k==3){
                int n=k==2?7:3,m=k==2?5:3;
                for(int i=0;i<n*m;i++){
                    int x=358+i%n*(891/n),y=138+i/n*(630/m);
                    Box(g,k==3?new[]{c,Hex("50C0BB"),Hex("929FEE"),Hex("E79CA6")}[i%4]:i==16?c:grey,x,y,891/n-14,630/m-14,17);
                }
            }else{
                Box(g,c,364,151,395,49,17);
                for(int i=0;i<10;i++)Box(g,dark&&i%3==0?Hex("6DDAC8"):grey,364,249+i*49,835-(i*113+k*75)%465,21,10);
                if(k==1)Box(g,c,1040,674,170,65,22);
            }
            b.Save("assets/stage/window-"+k+".png",ImageFormat.Png);
        }
    }
    static void Main(){
        foreach(string a in new[]{"qq:4673DE","wecom:217BBA","feishu:079C93","dingtalk:4769A7","applemusic:DD5570","netease:D6424E","spotify:168E68","qqmusic:12A19D"})
            Tile("apps/"+a.Split(':')[0],a.Split(':')[1],a.Contains("music")||a.StartsWith("netease")||a.StartsWith("spotify")?1:0);
        foreach(string a in new[]{"aliyun:765DD6","baidu.ico:3774D5","quark:1696B6","xunlei:2A64B9"})Tile("drives/"+a.Split(':')[0],a.Split(':')[1],2);
        foreach(string a in new[]{"codex:2276AC","antigravity:765BBF","claude:C36846"})
            foreach(string suffix in new[]{"","-light","-dark"})Tile("accounts/"+a.Split(':')[0]+suffix,a.Split(':')[1],3);
        Tile("accounts/book","4077C7",8);
        for(int i=0;i<5;i++){
            string col=new[]{"ECAA26","3978E0","DC5359","EB8741","283950"}[i];
            Tile("stage/icon-"+i,col,new[]{8,5,4,7,6}[i]);Window(i,col);
        }
    }
}

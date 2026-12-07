namespace SalesPro.WinForms;
partial class LoginForm {
 private System.ComponentModel.IContainer? components = null;
 protected override void Dispose(bool disposing) { if(disposing) components?.Dispose(); base.Dispose(disposing); }
 private Label brand = null!;
private Label subtitle = null!;
private Label userLabel = null!;
private TextBox username = null!;
private Label passLabel = null!;
private TextBox password = null!;
private Button signIn = null!;
 private void InitializeComponent() {
 components = new System.ComponentModel.Container();
 SuspendLayout();
 brand = new Label();
brand.Name = "brand"; brand.Location = new Point(35,25); brand.Size = new Size(370,55);
brand.Text = "SalesPro";
brand.ForeColor=Color.FromArgb(23,37,60); brand.Font=new Font("Segoe UI",30F,FontStyle.Bold); brand.BackColor=Color.Transparent;
subtitle = new Label();
subtitle.Name = "subtitle"; subtitle.Location = new Point(38,85); subtitle.Size = new Size(360,30);
subtitle.Text = "Sales Management System";
subtitle.ForeColor=Color.FromArgb(23,37,60); subtitle.Font=new Font("Segoe UI",12F,FontStyle.Regular); subtitle.BackColor=Color.Transparent;
userLabel = new Label();
userLabel.Name = "userLabel"; userLabel.Location = new Point(38,125); userLabel.Size = new Size(360,24);
userLabel.Text = "Username";
userLabel.ForeColor=Color.FromArgb(23,37,60); userLabel.Font=new Font("Segoe UI",12F,FontStyle.Regular); userLabel.BackColor=Color.Transparent;
username = new TextBox();
username.Name = "username"; username.Location = new Point(38,151); username.Size = new Size(360,30);

passLabel = new Label();
passLabel.Name = "passLabel"; passLabel.Location = new Point(38,190); passLabel.Size = new Size(360,24);
passLabel.Text = "Password";
passLabel.ForeColor=Color.FromArgb(23,37,60); passLabel.Font=new Font("Segoe UI",12F,FontStyle.Regular); passLabel.BackColor=Color.Transparent;
password = new TextBox();
password.Name = "password"; password.Location = new Point(38,216); password.Size = new Size(360,30);
password.UseSystemPasswordChar=true;
signIn = new Button();
signIn.Name = "signIn"; signIn.Location = new Point(38,270); signIn.Size = new Size(360,46);
signIn.Text = "Sign in";
signIn.FlatStyle=FlatStyle.Flat; signIn.FlatAppearance.BorderSize=0; signIn.ForeColor=Color.FromArgb(255,255,255); signIn.BackColor=Color.FromArgb(38,120,223); signIn.Cursor=Cursors.Hand; signIn.Click += SignIn_Click;
 Controls.Add(brand);
Controls.Add(subtitle);
Controls.Add(userLabel);
Controls.Add(username);
Controls.Add(passLabel);
Controls.Add(password);
Controls.Add(signIn);
 Name="LoginForm"; ClientSize=new Size(440,350); BackColor=Color.FromArgb(240,244,250); Font=new Font("Segoe UI",10F); AutoScaleMode=AutoScaleMode.Font;
 Text="SalesPro - Sign in"; StartPosition=FormStartPosition.CenterScreen; FormBorderStyle=FormBorderStyle.FixedDialog; MaximizeBox=false; AcceptButton=signIn;
 ResumeLayout(false);
 }
}
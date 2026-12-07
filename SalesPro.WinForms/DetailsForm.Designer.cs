namespace SalesPro.WinForms;
partial class DetailsForm {
 private System.ComponentModel.IContainer? components = null;
 protected override void Dispose(bool disposing) { if(disposing) components?.Dispose(); base.Dispose(disposing); }
 private Label title = null!;
private Label summary = null!;
private DataGridView items = null!;
private Button close = null!;
 private void InitializeComponent() {
 components = new System.ComponentModel.Container();
 SuspendLayout();
 title = new Label();
title.Name = "title"; title.Location = new Point(20,15); title.Size = new Size(790,40);
title.Text = "Order Details";
title.ForeColor=Color.FromArgb(23,37,60); title.Font=new Font("Segoe UI",22F,FontStyle.Bold); title.BackColor=Color.Transparent;
summary = new Label();
summary.Name = "summary"; summary.Location = new Point(20,65); summary.Size = new Size(790,110);
summary.Text = "Order summary";
summary.ForeColor=Color.FromArgb(23,37,60); summary.Font=new Font("Segoe UI",12F,FontStyle.Regular); summary.BackColor=Color.Transparent;
items = new DataGridView();
items.Name = "items"; items.Location = new Point(20,185); items.Size = new Size(810,260);
items.ReadOnly=true; items.AllowUserToAddRows=false; items.AllowUserToDeleteRows=false; items.AutoSizeColumnsMode=DataGridViewAutoSizeColumnsMode.Fill; items.SelectionMode=DataGridViewSelectionMode.FullRowSelect; items.MultiSelect=false; items.RowHeadersVisible=false; items.BackgroundColor=Color.White; items.BorderStyle=BorderStyle.None; items.AutoGenerateColumns=true; items.AutoSizeRowsMode=DataGridViewAutoSizeRowsMode.AllCells;
close = new Button();
close.Name = "close"; close.Location = new Point(680,465); close.Size = new Size(150,38);
close.Text = "Close";
close.FlatStyle=FlatStyle.Flat; close.FlatAppearance.BorderSize=0; close.ForeColor=Color.FromArgb(255,255,255); close.BackColor=Color.FromArgb(38,120,223); close.Cursor=Cursors.Hand; close.Click += Close_Click;
 Controls.Add(title);
Controls.Add(summary);
Controls.Add(items);
Controls.Add(close);
 Name="DetailsForm"; ClientSize=new Size(850,520); BackColor=Color.FromArgb(240,244,250); Font=new Font("Segoe UI",10F); AutoScaleMode=AutoScaleMode.Font;
 Text="Order details"; StartPosition=FormStartPosition.CenterParent;
 ResumeLayout(false);
 }
}